defmodule ThrottleEx.Sweeper do
  @moduledoc """
  Periodic sweeper that stops buckets that have not been used for `:ttl_ms`.

  Buckets are created lazily per key, which is convenient for bounded keys
  (`:login`, `:checkout`) but leaks processes when keys are high-cardinality
  (per user, per IP, per API token). Add the sweeper to your supervision tree
  to reclaim those processes:

      children = [
        {ThrottleEx.Sweeper, ttl_ms: 60_000, interval_ms: 5_000}
      ]

  The sweeper stops a bucket with a normal `GenServer.stop/2`, so clients
  blocked in a call receive the reply from the call already in flight. A later
  check for the same key creates a fresh, full bucket.

  Options are validated when the sweeper starts:

    * `:ttl_ms` - idle time in milliseconds after which a bucket is stopped (default `60_000`)
    * `:interval_ms` - delay between sweeps in milliseconds (default `5_000`)
  """

  use GenServer

  @default_interval_ms 5_000
  @default_ttl_ms 60_000

  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc false
  def sweep(ttl_ms) when is_integer(ttl_ms) and ttl_ms > 0 do
    ThrottleEx.Registry
    |> Registry.select([{{:_, :"$1", :_}, [], [:"$1"]}])
    |> Enum.filter(&idle?(&1, ttl_ms))
    |> Enum.each(&stop_bucket/1)
  end

  @impl true
  def init(opts) do
    interval_ms = Keyword.get(opts, :interval_ms, @default_interval_ms)
    ttl_ms = Keyword.get(opts, :ttl_ms, @default_ttl_ms)

    unless is_integer(interval_ms) and interval_ms > 0 do
      raise ArgumentError,
            ":interval_ms must be a positive integer, got: #{inspect(interval_ms)}"
    end

    unless is_integer(ttl_ms) and ttl_ms > 0 do
      raise ArgumentError, ":ttl_ms must be a positive integer, got: #{inspect(ttl_ms)}"
    end

    schedule(interval_ms)
    {:ok, %{interval_ms: interval_ms, ttl_ms: ttl_ms}}
  end

  @impl true
  def handle_info(:sweep, state) do
    sweep(state.ttl_ms)
    schedule(state.interval_ms)
    {:noreply, state}
  end

  defp idle?(pid, ttl_ms) do
    Process.alive?(pid) and GenServer.call(pid, :idle_ms, 1_000) >= ttl_ms
  catch
    :exit, _reason -> false
  end

  defp stop_bucket(pid) do
    GenServer.stop(pid, :normal, 1_000)
    :ok
  catch
    :exit, _reason -> :ok
  end

  defp schedule(interval_ms) do
    Process.send_after(self(), :sweep, interval_ms)
  end
end
