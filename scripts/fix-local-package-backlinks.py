#!/usr/bin/env python3
"""Patch XcodeGen's omitted package backlink for this project's sole local package.

XcodeGen currently writes XCSwiftPackageProductDependency entries for local
packages without their `package = ...;` backlink. xcodebuild often tolerates
that omission, while Xcode.app can report a missing package product. This
idempotent post-generation hook restores the canonical link.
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

    # A local package at path `.` otherwise inherits the checkout directory's
    # name in the project navigator. Keep the committed project stable when it
    # is generated from a differently named worktree or clone directory.
    checkout_name = Path.cwd().name
    canonical_name = projects[0].stem
    if checkout_name != canonical_name:
        new_text = new_text.replace(f"/* {checkout_name} */", f"/* {canonical_name} */")
        new_text = new_text.replace(
            f'name = "{checkout_name}"; path = .;',
            f"name = {canonical_name}; path = .;",
        )

    if new_text != text:
        pbxproj_path.write_text(new_text)
    print(f"patched {patched} local package product backlink(s) in {pbxproj_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
