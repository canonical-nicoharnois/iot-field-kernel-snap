# Signing keys

This kernel snap ships `kernel.img`, a FIT image holding a unified kernel image
(UKI: the kernel and the initrd) and the device trees of the Genio EVKs. Three
key pairs sign it. This directory, which sits next to `snap/` in the project,
is where you put them.

Nothing is generated automatically here, and nothing in this directory is ever
committed -- see `.gitignore`. Without keys, the build still works, with
defaults that are fine for development and useless for secure boot (see
below).

| files                              | what it signs                                   | default without the files             |
|------------------------------------|-------------------------------------------------|---------------------------------------|
| `uki.key`, `uki.pem`               | the kernel, then the UKI around it (UEFI)       | a throwaway pair, generated per build |
| `u-boot.key`, `u-boot.crt`         | the configurations of the FIT image             | the MediaTek example keys             |
| `u-boot-img.key`, `u-boot-img.crt` | each image of the FIT image (UKI, device trees) | the MediaTek example keys             |

All files are PEM. The four FIT files go together: all of them, or none.

## The UKI key

```sh
openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 7300 \
  -keyout uki.key -out uki.pem \
  -subj "/CN=My Company UKI signing key/"
chmod 600 uki.key
```

`-days 7300` is 20 years. Pick a lifetime longer than the devices will live: an
expired certificate is a brick if the firmware checks validity dates. RSA-2048
with SHA-256 is what `sbsign` and the UEFI implementations in use here handle
without argument; RSA-4096 also works.

Both the kernel and the UKI are signed with it. With secure boot, U-Boot checks
the UKI against its UEFI `db`, then the systemd-stub of the UKI (systemd 255)
loads the kernel through U-Boot, which checks it against `db` too: an unsigned
kernel fails with "Security violation".

The certificate is shipped at the root of the snap as `uefi.crt`, the same as
Canonical's own kernel snaps do. Nothing in snapd reads that file. It is there
so that whoever builds the gadget can put it in the U-Boot `db` (the gadget
`keys/uefi-db.crt`), and so you can tell after the fact which key signed a
given snap:

```sh
openssl x509 -in uefi.crt -noout -subject -dates -fingerprint
```

With the throwaway default, only a gadget built with that very `uefi.crt`
boots the snap with secure boot.

## The FIT keys

`u-boot` signs the configurations of `kernel.img` (one per gadget platform and
per overlay), `u-boot-img` each of its images, as the U-Boot of the gadget
requires with secure boot. U-Boot holds their public keys in its device tree:
they must be the keys of the gadget (`keys/u-boot.crt` and
`keys/u-boot-img.crt` of the gadget). By default both snaps use the MediaTek
example keys of the Yocto BSP (meta-rity), which are public: anyone can sign a
FIT image U-Boot accepts. Not for production.

```sh
for name in u-boot u-boot-img; do
  openssl req -x509 -newkey rsa:3072 -sha256 -nodes -days 7300 \
    -keyout ${name}.key -out ${name}.crt \
    -subj "/CN=My Company ${name} FIT key/"
done
chmod 600 u-boot.key u-boot-img.key
```

The signature algorithm follows the key size (`sha256,rsa3072` here).

## How the build uses them

The `signing` part takes this directory as its source and copies the keys into
`${CRAFT_STAGE}/signing/`:

- the `kernel` part signs the kernel image with `uki.key`;
- the `initrd` part builds the UKI around it and signs it with `uki.key`;
- the `fit-image` part (`snap/local/build-fit-image.sh`) builds `kernel.img`
  and signs it with the FIT keys.

The private keys are staged but deliberately not primed, so they do not end up
inside the snap.

Because the directory is a part source, dropping a key in here after a build is
enough: craft-parts sees the change and re-runs the `signing` part and the parts
after it. Nothing extra to clean.

## What still has to happen on the device

Signing does not make the board check anything. On MediaTek Genio, the earlier
boot stages (BL2, BL31, OP-TEE, U-Boot) are verified by MediaTek's own
mechanism, keyed by fuses in the SoC. U-Boot verifies `kernel.img`: it must be
built with secure boot (the `-secure` platforms of the gadget), with the FIT
public keys in its device tree and `uefi.crt` in its UEFI `db`. Until then, the
signatures are carried along and never checked.

Once the firmware does report secure boot as enabled, the kernel notices and locks
itself down (`CONFIG_LOCK_DOWN_IN_SECURE_BOOT=y`). From then on it only loads
modules signed by a key it trusts. The modules inside the snap are fine -- the
kernel build signs them with a key it generates and embeds -- but out-of-tree or
DKMS modules built later will be refused unless you sign them with a key the
kernel trusts. On this kernel, the certificates of the U-Boot `db` are trusted
for modules too.
