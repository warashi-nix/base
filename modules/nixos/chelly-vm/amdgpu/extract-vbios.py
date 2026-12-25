import pathlib
import struct
import sys

# drivers/gpu/drm/amd/include/atombios.h の UEFI_ACPI_VFCT と VFCT_IMAGE_HEADER。
FIRST_IMAGE_OFFSET = 0x34
IMAGE_HEADER = struct.Struct("<IIIHHHHII")


def extract(vfct, device_dir, out):
    vendor = int((device_dir / "vendor").read_text(), 16)
    device = int((device_dir / "device").read_text(), 16)
    table = vfct.read_bytes()
    (offset,) = struct.unpack_from("<I", table, FIRST_IMAGE_OFFSET)
    while offset + IMAGE_HEADER.size <= len(table):
        fields = IMAGE_HEADER.unpack_from(table, offset)
        start = offset + IMAGE_HEADER.size
        length = fields[8]
        image = table[start:start + length]
        # kernel は bus 番号も照合するが、firmware の bus 番号は sysfs と一致すると
        # 限らない。iGPU は 1 つなので vendor と device で選ぶ。
        if length and len(image) == length and fields[3:5] == (vendor, device):
            if image[:2] != b"\x55\xaa":
                sys.exit("VBIOS image lacks the option ROM signature")
            out.write_bytes(image)
            return
        offset = start + length
    sys.exit(f"VFCT has no VBIOS for {vendor:04x}:{device:04x}")


if __name__ == "__main__":
    extract(*map(pathlib.Path, sys.argv[1:4]))
