#!/usr/bin/env python3
"""Checks that the proofs and the code name each other (proofs/correspondence.json).

- Every Lean name exists in proofs/Litmus (a theorem, def, structure, inductive or abbrev).
- Every code symbol exists in its file, and that file cites the Lean name (`Covering.x` or `Narrowing.x`).
- Every headline theorem is in docs/proofs.md and pinned in Litmus/Audit.lean.
- Every `Covering.x` / `Narrowing.x` that Sources, Tests or docs cite exists.

ANALYZERKIT in a path is analyzerkit's checkout (.build/checkouts/analyzerkit, or $ANALYZERKIT).
"""
import json, os, re, sys, glob

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
analyzerkit = os.environ.get("ANALYZERKIT", os.path.join(root, ".build/checkouts/analyzerkit"))
errors = []

declared = set()
for path in glob.glob(os.path.join(root, "proofs/Litmus/*.lean")):
    module = os.path.splitext(os.path.basename(path))[0]
    for match in re.finditer(r"^(?:theorem|def|structure|inductive|abbrev)\s+([A-Za-z_][A-Za-z0-9_']*)", open(path).read(), re.M):
        declared.add(f"{module}.{match.group(1)}")

def resolve(path):
    return path.replace("ANALYZERKIT", analyzerkit) if path.startswith("ANALYZERKIT") else os.path.join(root, path)

spec = json.load(open(os.path.join(root, "proofs/correspondence.json")))
proofs_doc = open(os.path.join(root, "docs/proofs.md")).read()
audit = open(os.path.join(root, "proofs/Litmus/Audit.lean")).read()
for entry in spec["entries"]:
    lean = entry["lean"]
    if lean not in declared:
        errors.append(f"{lean}: not declared in proofs/Litmus")
    if entry.get("headline"):
        if f"`{lean.split('.', 1)[1]}`" not in proofs_doc and f"`{lean}`" not in proofs_doc:
            errors.append(f"{lean}: headline theorem missing from docs/proofs.md")
        if f"#print axioms Litmus.{lean}" not in audit:
            errors.append(f"{lean}: headline theorem not pinned in proofs/Litmus/Audit.lean")
    for code in entry["code"]:
        path = resolve(code["file"])
        if not os.path.exists(path):
            errors.append(f"{lean}: {code['file']} does not exist")
            continue
        text = open(path).read()
        if code["symbol"] not in text:
            errors.append(f"{lean}: `{code['symbol']}` not in {code['file']}")
        if lean not in text:
            errors.append(f"{lean}: {code['file']} does not cite it")

cited = re.compile(r"\b((?:Covering|Narrowing)\.[A-Za-z_][A-Za-z0-9_']*)")
files = glob.glob(os.path.join(root, "Sources/**/*.swift"), recursive=True)
files += glob.glob(os.path.join(root, "Tests/**/*.swift"), recursive=True)
files += [os.path.join(root, "docs/proofs.md")]
for path in files:
    for match in cited.finditer(open(path).read()):
        if match.group(1).endswith(".lean"):
            continue
        if match.group(1) not in declared:
            errors.append(f"{os.path.relpath(path, root)} cites {match.group(1)}, which proofs/Litmus does not declare")

for error in sorted(set(errors)):
    print(f"trace: {error}")
print(f"trace: {len(spec['entries'])} entries, {len(declared)} Lean names, {len(set(errors))} problem(s)")
sys.exit(1 if errors else 0)
