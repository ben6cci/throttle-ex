defmodule ThrottleEx.Bucket do
  @moduledoc """
  `GenServer` that owns the token bucket for a single key.

  Tokens refill lazily inside `handle_call/3`, using the monotonic clock, so
  an idle bucket costs nothing between checks. The process is started under
  `ThrottleEx.BucketSupervisor` with `restart: :temporary`: after a crash the
  next check creates a fresh, full bucket.
  """

  use GenServer

  @type state :: %{
          rate: pos_integer() | float(),
          burst: pos_integer(),
          tokens: float(),
          last_refill_ms: integer(),
          last_used_ms: integer()
        }

  def child_spec(opts) do
    bucket = Keyword.fetch!(opts, :bucket)

    %{
      id: {__MODULE__, bucket},
      start: {__MODULE__, :start_link, [opts]},
      restart: :temporary,
      shutdown: 5_000,
      type: :worker
    }
  end

  def start_link(opts) do
    bucket = Keyword.fetch!(opts, :bucket)
    GenServer.start_link(__MODULE__, opts, name: {:via, Registry, {ThrottleEx.Registry, bucket}})
  end

  @impl true
  def init(opts) do
    rate = Keyword.get(opts, :rate, 10)
    burst = Keyword.get(opts, :burst, 10)

    unless is_number(rate) and rate > 0 do
      raise ArgumentError, ":rate must be a positive number, got: #{inspect(rate)}"
    end

    unless is_integer(burst) and burst > 0 do
      raise ArgumentError, ":burst must be a positive integer, got: #{inspect(burst)}"
    end

    now = now_ms()

    state = %{
      rate: rate,
      burst: burst,
      tokens: burst * 1.0,
      last_refill_ms: now,
      last_used_ms: now
    }

    {:ok, state}
  end

  @impl true
  def handle_call(:idle_ms, _from, state) do
    {:reply, max(now_ms() - state.last_used_ms, 0), state}
  end

  def handle_call({:check, cost}, _from, state) do
    unless is_integer(cost) and cost > 0 do
      raise ArgumentError, ":cost must be a positive integer, got: #{inspect(cost)}"
    end

    now = now_ms()
    tokens = refill(state, now)

    if tokens >= cost do
      remaining = tokens - cost

      {:reply, {:ok, floor(remaining)},
       %{state | tokens: remaining, last_refill_ms: now, last_used_ms: now}}
    else
      retry_after_ms = ceil((cost - tokens) / state.rate * 1000)

      {:reply, {:error, {:rate_limited, max(retry_after_ms, 1)}},
       %{state | tokens: tokens, last_refill_ms: now, last_used_ms: now}}
    end
  end

  defp refill(%{tokens: tokens, burst: burst, rate: rate, last_refill_ms: last}, now) do
    elapsed_ms = max(now - last, 0)
    min(burst * 1.0, tokens + elapsed_ms * rate / 1000)
  end

  defp now_ms, do: System.monotonic_time(:millisecond)
end
