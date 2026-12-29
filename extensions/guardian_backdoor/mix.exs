defmodule Guardian.Backdoor.Mixfile do
  use Mix.Project

  @version "1.1.2"
  @source_url "https://github.com/ueberauth/guardian"
  @source_path "extensions/guardian_backdoor"
  @maintainers [
    "Daniel Neighman",
    "Sean Callan",
    "Sonny Scroggin"
  ]

  def project do
    [
      app: :guardian_backdoor,
      version: @version,
      package: package(),
      maintainers: @maintainers,
      description: "A plug to write faster acceptance tests by skipping the sign-in process.",
      homepage_url: "#{@source_url}/tree/main/#{@source_path}",
      source_url: @source_url,
      elixir: "~> 1.14",
      deps: deps(),
      docs: docs()
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp deps do
    [
      guardian_dep(),
      {:plug, "~> 1.3.3 or ~> 1.4"},
      {:ex_doc, ">= 0.0.0", only: :dev, runtime: false},
      {:credo, ">= 0.0.0", only: [:dev, :test], runtime: false}
    ]
  end

  defp docs do
    [
      main: "readme",
      source_url_pattern:
        "#{@source_url}/blob/guardian_backdoor-v#{@version}/#{@source_path}/%{path}#L%{line}",
      extras: ["README.md"]
    ]
  end

  defp package do
    [
      maintainers: @maintainers,
      licenses: ["MIT"],
      links: %{GitHub: "#{@source_url}/tree/main/#{@source_path}"},
      files: ~w(lib) ++ ~w(LICENSE mix.exs README.md)
    ]
  end

  # Develop and test against the core library in this repository. Set
  # HEX_PUBLISH to build the package against the published Hex release.
  defp guardian_dep do
    if System.get_env("HEX_PUBLISH"),
      do: {:guardian, "~> 2.4 and >= 2.4.1"},
      else: {:guardian, path: "../.."}
  end
end
