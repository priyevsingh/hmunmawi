## What this changes

<!-- One or two sentences. Link the issue or discussion if there is one. -->

## How I checked it

- [ ] `swift test` passes
- [ ] Ran the app (`scripts/make-app.sh debug`) and looked at the changed screen in light and dark appearance
- [ ] No keys, tokens or personal data in the code, tests or screenshots
- [ ] Every commit has a `Signed-off-by` line (`git commit -s`)
- [ ] If this PR is (or is part of) a release: after merge and `release.sh`, the exact signed build will be installed and thoroughly tested on the coordinating Mac, and `publish-release.sh` will not run until `build/mac-test-<version>.record` matches that zip
