#!/usr/bin/env python3
"""Patch XcodeGen's omitted package backlink for this project's sole local package.

XcodeGen currently writes XCSwiftPackageProductDependency entries for local
packages without their `package = ...;` backlink. xcodebuild often tolerates
that omission, while Xcode.app can report a missing package product. This
idempotent post-generation hook restores the canonical link. It also stabilises
the local package file reference, whose generated UUID/name otherwise depend on
the checkout directory.
"""

from pathlib import Path
import re
import sys


def fail(message):
    print(f"error: {message}", file=sys.stderr)
    return 1


def main():
    projects = sorted(Path.cwd().glob("*.xcodeproj"))
    if len(projects) != 1:
        return fail(f"expected exactly one .xcodeproj in {Path.cwd()}, found {len(projects)}")

    pbxproj_path = projects[0] / "project.pbxproj"
    text = pbxproj_path.read_text()

    local_begin = "/* Begin XCLocalSwiftPackageReference section */"
    local_end = "/* End XCLocalSwiftPackageReference section */"
    if local_begin not in text or local_end not in text:
        return fail("no XCLocalSwiftPackageReference section found")
    local_section = text.split(local_begin, 1)[1].split(local_end, 1)[0]
    local_matches = re.findall(r"^\s*([A-Z0-9]+) /\* (XCLocalSwiftPackageReference [^*]+) \*/ = \{", local_section, re.MULTILINE)
    if len(local_matches) != 1:
        return fail(f"expected exactly one local Swift package reference, found {len(local_matches)}")
    local_id, local_comment = local_matches[0]

    product_begin = "/* Begin XCSwiftPackageProductDependency section */"
    product_end = "/* End XCSwiftPackageProductDependency section */"
    if product_begin not in text or product_end not in text:
        return fail("no XCSwiftPackageProductDependency section found")

    patched = 0

    def patch_product(match):
        nonlocal patched
        block = match.group(0)
        if re.search(r"^\s*package =", block, re.MULTILINE):
            return block
        insertion = f"\t\t\tpackage = {local_id} /* {local_comment} */;\n"
        if "\t\t\tproductName = " not in block:
            return block
        patched += 1
        return block.replace("\t\t\tproductName = ", insertion + "\t\t\tproductName = ", 1)

    start = text.index(product_begin)
    end = text.index(product_end, start)
    prefix = text[:start]
    section = text[start:end]
    suffix = text[end:]
    section = re.sub(
        r"^\s*[A-Z0-9]+ /\* [^*]+ \*/ = \{\n\s*isa = XCSwiftPackageProductDependency;\n(?:\s*[^\n]*\n)+?\s*\};",
        patch_product,
        section,
        flags=re.MULTILINE,
    )
    new_text = prefix + section + suffix

    canonical_name = projects[0].stem
    stable_package_id = "0C0FFEE0C0FFEE0C0FFEE001"
    package_file_pattern = re.compile(
        r"^\s*([A-Z0-9]{24}) /\* [^*]+ \*/ = \{"
        r"isa = PBXFileReference; lastKnownFileType = folder; "
        r"name = (?:\"[^\"]+\"|[^;]+); path = \.; sourceTree = SOURCE_ROOT; \};$",
        re.MULTILINE,
    )
    package_file_matches = list(package_file_pattern.finditer(new_text))
    if len(package_file_matches) != 1:
        return fail(
            "expected exactly one local package folder file reference, "
            f"found {len(package_file_matches)}"
        )

    package_file_match = package_file_matches[0]
    generated_package_id = package_file_match.group(1)
    if generated_package_id != stable_package_id:
        if stable_package_id in new_text:
            return fail(f"stable local package UUID {stable_package_id} is already in use")
        new_text = new_text.replace(generated_package_id, stable_package_id)
        package_file_match = package_file_pattern.search(new_text)
        if package_file_match is None:
            return fail("local package folder file reference disappeared while stabilising it")

    canonical_file_reference = (
        f"\t\t{stable_package_id} /* {canonical_name} */ = {{isa = PBXFileReference; "
        f"lastKnownFileType = folder; name = {canonical_name}; path = .; sourceTree = SOURCE_ROOT; }};"
    )
    new_text = new_text[: package_file_match.start()] + canonical_file_reference + new_text[package_file_match.end() :]
    new_text = re.sub(
        rf"{stable_package_id} /\* [^*]+ \*/",
        f"{stable_package_id} /* {canonical_name} */",
        new_text,
    )

    # XcodeGen patch versions have ordered this folder reference differently.
    # Pin it at the end of the file-reference section so regeneration is
    # byte-stable across the small supported XcodeGen range as well as across
    # checkout directory names.
    canonical_file_reference += "\n"
    if new_text.count(canonical_file_reference) != 1:
        return fail("canonical local package file reference is not unique")
    new_text = new_text.replace(canonical_file_reference, "", 1)
    file_reference_end = "/* End PBXFileReference section */"
    if file_reference_end not in new_text:
        return fail("no PBXFileReference end marker found")
    new_text = new_text.replace(file_reference_end, canonical_file_reference + file_reference_end, 1)

    if new_text != text:
        pbxproj_path.write_text(new_text)
    print(f"patched {patched} local package product backlink(s) in {pbxproj_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
