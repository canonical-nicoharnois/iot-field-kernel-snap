# Mediatek kernel snap

## Overview

This snap provides a Mediatek Genio kernel.

This snap has been tested and works with the Genio 1200 EVK board.

## Building

```
  snap install --classic snapcraft
  snapcraft pack --platform arm64
```

`kernel.img` is a signed FIT image holding the UKI and the device trees of the
Genio EVKs, for the gadget snap with FIT support (with or without secure boot).

To build the legacy layout, where `kernel.img` is the UKI itself, as in the
kernel team's snap:

```
  snapcraft pack --platform arm64-uki
```

The gadget snap boots it without secure boot; with secure boot, it refuses
it, as its device trees are not verified.
