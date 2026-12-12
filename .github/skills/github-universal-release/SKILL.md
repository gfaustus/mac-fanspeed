---
name: github-universal-release
description: Publishes signed or unsigned macOS universal binaries as GitHub releases with automatic Intel and Apple Silicon verification.
---

# GitHub Universal Release Skill

## Release Path

1. Update `main` with tested source changes.
2. Build and test the application locally.
3. Update the version in `Resources/Info.plist`.
4. Commit the release workflow and packaging changes.
5. Create an annotated `vX.Y.Z` tag on the release commit.
6. Push the tag to trigger `.github/workflows/release.yml`.
7. Let GitHub Actions build separate `x86_64` and `arm64` artifacts.
8. Verify the downloaded artifacts contain the correct architecture.
9. Combine both artifacts with `lipo`.
10. Assemble `FanSpeed.app`.
11. Package `FanSpeed-X.Y.Z.dmg`.
12. Verify both application executables report `x86_64 arm64`.
13. Publish the GitHub release with `GITHUB_TOKEN`.

## Required Workflow Permissions

Set workflow permissions to allow write access to repository contents.

```yaml
permissions:
  contents: write
```

## Required Release Steps

Trigger on version tags.

```yaml
on:
  push:
    tags:
      - "v*"
```

Use `gh release create` inside Actions with `${{ github.token }}`.

```sh
gh release create "$GITHUB_REF_NAME" \
  "dist/FanSpeed-${GITHUB_REF_NAME#v}.dmg" \
  --repo "$GITHUB_REPOSITORY" \
  --title "FanSpeed ${GITHUB_REF_NAME#v}" \
  --notes "Universal macOS release for Apple Silicon and Intel Macs."
```

## Verification

Run these checks before completing deployment.

```sh
lipo -archs dist/FanSpeed.app/Contents/MacOS/FanSpeed
lipo -archs dist/FanSpeed.app/Contents/Resources/fanspeed_helper
shasum -a 256 dist/FanSpeed-*.dmg
git ls-remote origin refs/tags/vX.Y.Z refs/heads/main
```

Verify the release page contains the DMG asset and its checksum matches the locally generated checksum.
