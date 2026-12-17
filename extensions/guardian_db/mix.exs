defmodule Guardian.DB.Mixfile do
  use Mix.Project

  @version "3.0.0"
  @source_url "https://github.com/ueberauth/guardian"
  @source_path "extensions/guardian_db"

  def project do
    [
      name: "Guardian.DB",
      app: :guardian_db,
      version: @version,
      description: "DB tracking for token validity",
      elixir: "~> 1.14",
      elixirc_paths: elixirc_paths(Mix.env()),
      package: package(),
      docs: docs(),
      build_embedded: Mix.env() == :prod,
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      test_coverage: [tool: ExCoveralls]
    ]
  end

  def cli do
    [
      preferred_envs: [
        coveralls: :test,
        "coveralls.html": :test,
        "coveralls.json": :test
      ]
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      guardian_dep(),
      {:ecto, "~> 3.0"},
      {:ecto_sql, "~> 3.1"},
      {:postgrex, "~> 0.13", optional: true},

      # Tools
      {:dialyxir, ">= 0.0.0", only: :dev, runtime: false},
      {:credo, ">= 0.0.0", only: [:dev, :test], runtime: false},
      {:excoveralls, ">= 0.0.0", only: :test, runtime: false},
      {:temporary_env, ">= 0.0.0", only: :test, runtime: false},
      {:ex_doc, ">= 0.0.0", only: :dev, runtime: false},
      {:inch_ex, ">= 0.0.0", only: :dev, runtime: false},
      {:mox, ">= 0.0.0", only: :test}
    ]
  end

  defp package do
    [
      maintainers: ["Daniel Neighman", "Sean Callan", "Sonny Scroggin", "Yordis Prieto"],
      licenses: ["MIT"],
      links: %{GitHub: "#{@source_url}/tree/main/#{@source_path}"},
      files: [
        "lib",
        "CHANGELOG.md",
        "LICENSE",
        "mix.exs",
        "README.md",
        "priv/templates"
      ]
    ]
  end

  defp docs do
    [
      main: "readme",
      homepage_url: "#{@source_url}/tree/main/#{@source_path}",
      source_url: @source_url,
      source_url_pattern:
        "#{@source_url}/blob/guardian_db-v#{@version}/#{@source_path}/%{path}#L%{line}",
      extras: ["CHANGELOG.md", "README.md"]
    ]
  end

  defp aliases do
    [
      test: [
        "ecto.drop --quiet",
        "ecto.create --quiet",
        "guardian.db.gen.migration",
        "ecto.migrate",
        "test"
      ]
    ]
  end

  # Develop and test against the core library in this repository. Set
  # HEX_PUBLISH to build the package against the published Hex release.
  defp guardian_dep do
    if System.get_env("HEX_PUBLISH"),
      do: {:guardian, "~> 1.0 or ~> 2.0"},
      else: {:guardian, path: "../.."}
  end
end
