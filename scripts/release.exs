# Release steps for a rustler_precompiled library, run by the `release:*` mise tasks (see README.md).
#
#   build   Bumps @version in mix.exs (version from the `usage_version` env var), commits it, then
#           tags `nif-v<version>` and pushes that tag to the `github` remote, which builds the NIFs.
#   check   Before downloading the NIFs: the build tag exists on GitHub and `v<version>` doesn't yet.
#   tag     After downloading: commits the checksum file and tags it `v<version>` for the apps,
#           pushed to `origin` and `github` (a `v` tag doesn't start a build).
#
# The same file is used by ex_webp and ex_sysinfo, keep them equal.

defmodule Release do
  @mix_exs "mix.exs"
  @version_regex ~r/^  @version "([^"]+)"$/m

  def main(["build"]) do
    version = System.get_env("usage_version") || fail("Usage: mise run release:build <version>")

    Regex.match?(~r/^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/, version) ||
      fail("Invalid version #{inspect(version)}, expected for example 0.1.16")

    clean_tree!([])
    tag = "nif-v#{version}"

    if local_tag?(tag) or remote_tag?("github", tag),
      do: fail("#{tag} already exists, a version is only built once: use a new version")

    if version == current_version() do
      info("@version is already #{version}")
    else
      File.write!(
        @mix_exs,
        Regex.replace(@version_regex, File.read!(@mix_exs), ~s(  @version "#{version}"), global: false)
      )

      git!(["commit", "-m", "Bump version to #{version}", "--", @mix_exs])
    end

    git!(["tag", tag])
    git!(["push", "github", tag])

    info("""

    The NIFs of #{version} are being built: #{github_url()}/actions
    When all jobs are green: mise run release:finish\
    """)
  end

  def main(["check"]) do
    version = current_version()
    tag = "nif-v#{version}"

    remote_tag?("github", tag) ||
      fail("#{tag} is not on GitHub, run `mise run release:build #{version}` first")

    if local_tag?("v#{version}") or remote_tag?("origin", "v#{version}"),
      do: fail("v#{version} already exists, #{version} is already released")

    clean_tree!(checksum_files())
    info("Downloading the NIFs of #{version}, this fails when the workflow is not done yet")
  end

  def main(["tag"]) do
    version = current_version()
    files = checksum_files()

    Enum.any?(files, &(File.read!(&1) =~ "-v#{version}-")) ||
      fail("The checksum file has no NIFs of #{version}")

    git!(["add", "--" | files])

    if git_ok?(["diff", "--cached", "--quiet"]),
      do: info("The checksum file is already committed"),
      else: git!(["commit", "-m", "Update checksums for #{version}"])

    branch = git!(["branch", "--show-current"])
    branch != "" || fail("Not on a branch")

    git!(["tag", "v#{version}"])
    git!(["push", "origin", branch, "v#{version}"])
    git!(["push", "github", branch, "v#{version}"])

    info("\nReleased #{version}: use `tag: \"v#{version}\"` in the apps")
  end

  def main(_), do: fail("Usage: elixir scripts/release.exs build|check|tag")

  defp current_version do
    case Regex.run(@version_regex, File.read!(@mix_exs)) do
      [_, version] -> version
      nil -> fail("No `@version \"...\"` line in #{@mix_exs}")
    end
  end

  defp checksum_files, do: Path.wildcard("checksum-*.exs")

  # Uncommitted changes would end up in (or block) the release commits
  defp clean_tree!(allowed) do
    # `XY path` lines, not trimmed: X is a space for a file that isn't staged
    {status, 0} = System.cmd("git", ["status", "--porcelain"])

    changed =
      status
      |> String.split("\n", trim: true)
      |> Enum.map(&String.slice(&1, 3..-1//1))
      |> Enum.reject(&(&1 in allowed))

    changed == [] ||
      fail("Commit or stash these changes first:\n  " <> Enum.join(changed, "\n  "))
  end

  defp local_tag?(tag), do: git_ok?(["rev-parse", "--quiet", "--verify", "refs/tags/#{tag}"])
  defp remote_tag?(remote, tag), do: git!(["ls-remote", "--tags", remote, "refs/tags/#{tag}"]) != ""

  defp github_url do
    git!(["remote", "get-url", "github"]) |> String.replace_suffix(".git", "")
  end

  defp git!(args) do
    case System.cmd("git", args, stderr_to_stdout: true) do
      {output, 0} -> String.trim(output)
      {output, _} -> fail("git #{Enum.join(args, " ")} failed:\n#{output}")
    end
  end

  defp git_ok?(args), do: match?({_, 0}, System.cmd("git", args, stderr_to_stdout: true))

  defp info(message), do: IO.puts(message)

  defp fail(message) do
    IO.puts(:stderr, "error: " <> message)
    System.halt(1)
  end
end

Release.main(System.argv())
