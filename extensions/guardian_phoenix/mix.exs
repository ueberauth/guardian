defmodule GuardianPhoenix.MixProject do
  use Mix.Project

  @name :guardian_phoenix
  @version "2.0.1"
  @elixir_version "~> 1.14"
  @source_url "https://github.com/ueberauth/guardian"
  @source_path "extensions/guardian_phoenix"

  def project do
    production? = Mix.env() == :prod

    [
      app: @name,
      version: @version,
      elixir: @elixir_version,
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      build_embedded: production?,
      start_permanent: production?,
      test_coverage: [tool: ExCoveralls],
      xref: [exclude: [:phoenix]],
      dialyzer: [
        plt_add_deps: :transitive,
        plt_add_apps: [:mix],
        flags: [:race_conditions, :no_opaque]
      ],

      # Hex
      description: "Guardian & Phoenix integration",
      package: package(),

      # Docs
      name: "Guardian.Phoenix",
      docs: docs()
    ]
  end

  def cli do
    [preferred_envs: [coveralls: :test, "coveralls.html": :test, "coveralls.json": :test]]
  end

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      guardian_dep(),
      {:phoenix, "~> 1.6"},

      # Test
      {:jason, "~> 1.1", only: [:dev, :test], runtime: false},

      # Tools
      {:credo, ">= 0.0.0", only: [:dev, :test], runtime: false},
      {:dialyxir, ">= 1.0.0-rc4", only: [:dev], runtime: false},
      {:ex_doc, ">= 0.0.0", only: [:dev], runtime: false},
      {:excoveralls, ">= 0.0.0", only: [:test], runtime: false},
      {:inch_ex, ">= 0.0.0", only: [:dev], runtime: false}
    ]
  end

  defp package do
    [
      name: @name,
      files: [
        "lib",
        "mix.exs",
        "README*",
        "LICENSE*"
      ],
      maintainers: [
        "Daniel Neighman",
        "Sonny Scroggin",
        "Sean Callan",
        "Yordis Prieto"
      ],
      licenses: ["MIT"],
      links: %{"GitHub" => "#{@source_url}/tree/main/#{@source_path}"}
    ]
  end

  defp docs do
    [
      main: "readme",
      homepage_url: "#{@source_url}/tree/main/#{@source_path}",
      source_url: @source_url,
      source_url_pattern:
        "#{@source_url}/blob/guardian_phoenix-v#{@version}/#{@source_path}/%{path}#L%{line}",
      extras: ["README.md"]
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
