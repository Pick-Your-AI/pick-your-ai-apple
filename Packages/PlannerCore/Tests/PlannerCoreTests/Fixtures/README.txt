Only labelled synthetic frozen-contract fixtures belong in this test resource directory.

pricebook.json is byte-exact frozen-v1 synthetic input from research revision
7acbefbf4e4e700231e88be272bc89e3a73dde15, contracts/v1/examples/pricebook.json.
SHA-256: 716a848822fc2b182d226c597f7e50f4b00a0fe01ba5c03879e858ca6f0c9b46
pricebook-vectors.json contains 82 labelled structural mutations/valid cases of
that fixture, shared unchanged by Swift tests and tools/conformance/pricebook_vectors.py.
These are synthetic contract checks, never live prices or source-use acceptance.

governed-evaluator-golden.json holds the #70 Apple verdict expectations for every
case in evaluation-vectors.json. tools/conformance/governed_golden.py derives it
from those vector bytes (no Swift); `--check` fails on drift. Synthetic only.
