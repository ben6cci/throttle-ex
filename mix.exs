defmodule ThrottleEx.MixProject do
  use Mix.Project

  def project do
    [
      app: :throttle_ex,
      version: "0.1.0",
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {ThrottleEx.Application, []}
    ]
  end

  defp deps, do: []
end
