defmodule ThrottleEx do
  @moduledoc """
  Token bucket rate limiter backed by one supervised `GenServer` per bucket.

  Buckets are created lazily on the first `check/2` call for a key and are
  registered in `ThrottleEx.Registry`. Options are read at creation time:

    * `:rate` - tokens added per second (default #{10})
    * `:burst` - bucket capacity in tokens (default #{10})
    * `:cost` - tokens consumed by a single check (default `1`)

  ## Example

      case ThrottleEx.check(:login, rate: 5, burst: 10) do
        {:ok, remaining} -> {:allow, remaining}
        {:error, {:rate_limited, retry_after_ms}} -> {:retry, retry_after_ms}
      end
  """

  @default_rate 10
  @default_burst 10

  @typedoc "Bucket key used for registration and lookup."
  @type bucket :: atom() | String.t()

  @type check_result ::
          {:ok, non_neg_integer()}
          | {:error, {:rate_limited, pos_integer()}}
          | {:error, term()}

  @doc """
  Consumes `:cost` tokens from `bucket`, creating the bucket on first use.

  Returns `{:ok, remaining}` with the whole tokens left in the bucket, or
  `{:error, {:rate_limited, retry_after_ms}}` when the bucket does not hold
  enough tokens. `retry_after_ms` is the minimum time to wait before a call of
  the same cost can succeed.
  """
  @spec check(bucket(), keyword()) :: check_result()
  def check(bucket, opts \\ []) do
    cost = Keyword.get(opts, :cost, 1)

    case ensure_bucket(bucket, opts) do
      {:ok, pid} ->
        GenServer.call(pid, {:check, cost})

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Returns the pid backing `bucket`, or `{:error, :not_found}`.
  """
  @spec bucket_pid(bucket()) :: {:ok, pid()} | {:error, :not_found}
  def bucket_pid(bucket) do
    case Registry.lookup(ThrottleEx.Registry, bucket) do
      [{pid, _value}] -> {:ok, pid}
      [] -> {:error, :not_found}
    end
  end

  defp ensure_bucket(bucket, opts) do
    case bucket_pid(bucket) do
      {:ok, pid} ->
        {:ok, pid}

      {:error, :not_found} ->
        spec =
          {ThrottleEx.Bucket,
           bucket: bucket,
           rate: Keyword.get(opts, :rate, @default_rate),
           burst: Keyword.get(opts, :burst, @default_burst)}

        case DynamicSupervisor.start_child(ThrottleEx.BucketSupervisor, spec) do
          {:ok, pid} -> {:ok, pid}
          {:error, {:already_started, pid}} -> {:ok, pid}
          {:error, reason} -> {:error, reason}
        end
    end
  end
end
