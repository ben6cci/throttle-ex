defmodule ThrottleEx.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      {Registry, keys: :unique, name: ThrottleEx.Registry},
      {DynamicSupervisor, strategy: :one_for_one, name: ThrottleEx.BucketSupervisor}
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: ThrottleEx.Supervisor)
  end
end
