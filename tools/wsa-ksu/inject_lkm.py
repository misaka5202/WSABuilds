#!/usr/bin/env python3
"""Copy a NoMount metamodule zip and append one extra LKM entry into it."""
import shutil
import sys
import zipfile


def main(src, ko, dest_name, out):
    shutil.copyfile(src, out)
    with zipfile.ZipFile(out, "a", zipfile.ZIP_DEFLATED) as archive:
        archive.write(ko, dest_name)
    with zipfile.ZipFile(out) as archive:
        names = archive.namelist()
    if dest_name not in names:
        raise SystemExit(f"FAIL: {dest_name} missing after injection")
    print(f"PASS: injected {dest_name} into {out} ({len(names)} entries)")


if __name__ == "__main__":
    if len(sys.argv) != 5:
        raise SystemExit(
            "Usage: inject_lkm.py METAMODULE_ZIP LKM_KO ENTRY_NAME OUTPUT_ZIP"
        )
    main(*sys.argv[1:])
