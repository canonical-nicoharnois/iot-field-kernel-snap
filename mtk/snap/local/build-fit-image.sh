#!/bin/sh
# Build kernel.img: a signed FIT image holding the UKI and the device trees.
#
#   build-fit-image.sh <UKI> <dtbs dir> <platforms file> <keys dir> <output>
#
# UKI: the signed unified kernel image (kernel + initrd).
# dtbs dir: dtbs/mediatek/ of the kernel build.
# platforms file: platforms, base device trees and overlay directories (see
#   fit-platforms).
# keys dir: the FIT keys. u-boot.key/.crt sign the configurations,
#   u-boot-img.key/.crt every image, as the U-Boot of the gadget requires.
#
# U-Boot of the gadget:
#   secure devices:     bootm ${fit_addr_r}#conf-<platform>#conf-<platform>_<overlay>...
#                       checks the signatures, copies the UKI to its load
#                       address and starts it with the EFI loader;
#   non-secure devices: copies the UKI out of the FIT (imxtract kernel-1) and
#                       starts it with bootefi and the device tree of the
#                       firmware partition.
set -eu

uki="$1"
dtbs="$2"
platforms="$3"
keys="$4"
output="$5"

# Load addresses, valid on every Genio EVK (reserved memory of their device
# trees): the UKI at kernel_addr_r of the gadget, below the first reserved
# region at 0x50000000 (90 MB: the gadget U-Boot needs CONFIG_SYS_BOOTM_LEN
# above the default 80 MiB); the base device tree at fdt_addr_r, where it
# grows with the overlays.
kernel_load=0x49000000
fdt_load=0x44000000

work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

# Signature algorithm of a FIT key: sha256 with the size of its RSA key
algo() {
  openssl rsa -in "${keys}/$1.key" -noout -text |
    sed -n 's/^Private-Key: (\([0-9]*\) bit.*/sha256,rsa\1/p'
}
conf_algo="$(algo u-boot)"
img_algo="$(algo u-boot-img)"

# Image node name of a device tree: its path in dtbs/mediatek/, / as _
fdt_node() {
  echo "fdt-$(echo "$1" | tr / _)"
}

# add_fdt <path in dtbs/mediatek/> [load address]: the image, once
add_fdt() {
  node="$(fdt_node "$1")"
  grep -qx "${node}" "${work}/fdt-nodes" 2> /dev/null && return 0
  echo "${node}" >> "${work}/fdt-nodes"
  {
    echo "		${node} {"
    echo "			description = \"$1\";"
    echo "			data = /incbin/(\"${dtbs}/$1\");"
    echo "			type = \"flat_dt\";"
    echo "			arch = \"arm64\";"
    echo "			compression = \"none\";"
    if [ -n "${2:-}" ]; then
      echo "			load = <$2>;"
    fi
    echo "			hash-1 { algo = \"sha256\"; };"
    echo "			signature-1 { algo = \"${img_algo}\"; key-name-hint = \"u-boot-img\"; };"
    echo "		};"
  } >> "${work}/images"
}

# The device tree images and the configurations of each platform
grep -v -e '^#' -e '^[[:space:]]*$' "${platforms}" |
while read -r platform base dirs; do
  add_fdt "${base}" "${fdt_load}"
  cat >> "${work}/configurations" << EOC
		conf-${platform} {
			description = "${platform}";
			kernel = "kernel-1";
			fdt = "$(fdt_node "${base}")";
			signature-1 {
				algo = "${conf_algo}";
				key-name-hint = "u-boot";
				sign-images = "kernel", "fdt";
			};
		};
EOC
  for dir in ${dirs}; do
    for dtbo in "${dtbs}/${dir}"/*.dtbo; do
      name="${dtbo##*/}"
      add_fdt "${dir}/${name}"
      cat >> "${work}/configurations" << EOC
		conf-${platform}_${name} {
			description = "${platform}: ${dir}/${name}";
			fdt = "$(fdt_node "${dir}/${name}")";
			signature-1 {
				algo = "${conf_algo}";
				key-name-hint = "u-boot";
				sign-images = "fdt";
			};
		};
EOC
    done
  done
done

cat > "${work}/kernel.its" << EOI
/dts-v1/;

/ {
	description = "Ubuntu Core UKI and device trees for the MediaTek Genio EVKs";
	#address-cells = <1>;

	images {
		kernel-1 {
			description = "Ubuntu Core UKI (kernel and initrd)";
			data = /incbin/("${uki}");
			type = "kernel";
			arch = "arm64";
			os = "efi";
			compression = "none";
			load = <${kernel_load}>;
			entry = <${kernel_load}>;
			hash-1 { algo = "sha256"; };
			signature-1 { algo = "${img_algo}"; key-name-hint = "u-boot-img"; };
		};
$(cat "${work}/images")
	};

	configurations {
$(cat "${work}/configurations")
	};
};
EOI

mkimage -f "${work}/kernel.its" -k "${keys}" "${output}"
