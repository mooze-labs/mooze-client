## Summary

<!-- What changes for the user or the code, and why. -->

Closes #

## Tests

<!-- The tests this pull request adds or changes, and what each one asserts. -->

## Counter-proof

<!--
Required for every fix: run the new tests on the commit before the fix and
paste what failed there (test names and assertion messages).

    tools/counterproof.sh <commit before the fix> <test file>...

Exit 0 means every test failed there. For a change that fixes no defect
(docs, CI, a refactor), write "Not applicable: <reason>".
-->

## Mutations

<!--
Break each new guard on purpose and show that a test fails. Paste the
table and explain every survivor.

    tools/mutate.py --report mutations.md plan.json

For a change without a guard, write "Not applicable: <reason>".
-->

## Manual validation

<!-- Checks on a device, the network or the backend still to run, or "None". -->
