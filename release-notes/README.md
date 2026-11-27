# Release notes

Every release requires a nonempty, committed `release-notes/<tag>.md`, for example
`release-notes/v0.1.0.md`. Its Markdown becomes the GitHub Release description.
Describe user-visible changes, compatibility and relevant validation. No sample
sequences or alignment data belong here or elsewhere in this repository.

Commit the notes with the release changes and merge them into `main`. Create an
annotated `vX.Y.Z` or `vX.Y.Z-rc.N` tag on that commit (`N` starts at 1), then push
the tag. The release workflow checks the tag, requires its commit to be contained
in `origin/main`, builds and tests the binary, and publishes it only after the
checks pass. Existing releases are never overwritten. Release candidates are
marked as prereleases and do not become the latest stable release.

The release version belongs to Oxoscope and is independent of the HTSlib version.
Do not add a tag merely to test CI: branch pushes already run the complete build,
test and packaging procedure without publishing a GitHub Release.
