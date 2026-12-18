# ExWebp

This library is based on the work done by https://github.com/ryochin/thumbp

## Installation

If [available in Hex](https://hex.pm/docs/publish), the package can be installed
by adding `ex_webp` to your list of dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:ex_webp, "~> v0.1.8"}
  ]
end
```

Documentation can be generated with [ExDoc](https://github.com/elixir-lang/ex_doc)
and published on [HexDocs](https://hexdocs.pm). Once published, the docs can
be found at <https://hexdocs.pm/ex_webp>.

## Releasing

The NIFs are built by GitHub Actions and downloaded by `rustler_precompiled` from the GitHub release
`nif-v<version>`, checked against `checksum-*.exs`. Two tags, never moved or pushed twice:

| Tag              | On the commit                    | Used for                                   |
| ---------------- | -------------------------------- | ------------------------------------------ |
| `nif-v<version>` | that bumps `@version` in mix.exs | starts the workflow that builds the NIFs   |
| `v<version>`     | after it, with the checksum file | the dependency in the apps (`tag: "v..."`) |

A rebuild gives other checksums (the archives are not reproducible), so a published version is never
built again: when something is wrong after `nif-v<version>` was pushed, bump the version.

```sh
mise run release:build 0.1.16   # bump @version, commit, push the tag nif-v0.1.16: GitHub builds the NIFs
# wait until all jobs of the workflow are green
mise run release:finish         # write and commit the checksum file, tag and push v0.1.16
```

Then use `tag: "v0.1.16"` in the apps. Both tasks stop with an error when something is off: uncommitted
changes, a tag that already exists, a version that doesn't match, or NIFs that are missing because the
workflow isn't done or a job failed (`release:finish` can simply be run again then). A failed job can be
re-run in GitHub Actions, the jobs that already uploaded their NIF don't replace it (`overwrite_files: false`).

<details>
<summary>The same by hand</summary>

```sh
# 1. Bump @version in mix.exs and commit
git commit -am "Bump version to 0.1.16"

# 2. Build the NIFs, the workflow fails when the tag doesn't match @version
git tag nif-v0.1.16
git push github nif-v0.1.16

# 3. When all jobs of the workflow are green: download the NIFs and write the checksum file
mise run checksum
git commit -am "Update checksums for 0.1.16"

# 4. Tag the commit with the checksums for the apps (doesn't start a build)
git tag v0.1.16
git push origin main v0.1.16
git push github main v0.1.16
```

</details>
