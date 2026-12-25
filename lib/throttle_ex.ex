defmodule ThrottleEx do
  @moduledoc """
  Token bucket rate limiter backed by one supervised `GenServer` per bucket.

  Buckets are created lazily on the first `check/2` call for a key and are
  registered in `ThrottleEx.Registry`. Options are read at creation time:

    * `:rate` - tokens added per second (default #{10})
    * `:burst` - bucket capacity in tokens (default #{10})
    * `:cost` - tokens consumed by a single check (default `1`)

  If a bucket terminates between lookup and call (for example because
  `ThrottleEx.Sweeper` stopped it as idle), `check/2` retries once against a
  fresh bucket instead of exiting the caller.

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
    do_check(bucket, opts, cost, 2)
  end

  @doc """
  Returns the live pid backing `bucket`, or `{:error, :not_found}`.
  """
  @spec bucket_pid(bucket()) :: {:ok, pid()} | {:error, :not_found}
  def bucket_pid(bucket) do
    case Registry.lookup(ThrottleEx.Registry, bucket) do
      [{pid, _value}] ->
        if Process.alive?(pid), do: {:ok, pid}, else: {:error, :not_found}

      [] ->
        {:error, :not_found}
    end
  end

  defp do_check(bucket, opts, cost, retries) do
    case ensure_bucket(bucket, opts) do
      {:ok, pid} ->
        try do
          GenServer.call(pid, {:check, cost})
        catch
          :exit, {reason, _call} when reason in [:noproc, :normal] and retries > 0 ->
            do_check(bucket, opts, cost, retries - 1)
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp ensure_bucket(bucket, opts) do
    case bucket_pid(bucket) do
      {:ok, pid} -> {:ok, pid}
      {:error, :not_found} -> start_bucket(bucket, opts)
    end
  end

  defp start_bucket(bucket, opts) do
    spec =
      {ThrottleEx.Bucket,
       bucket: bucket,
       rate: Keyword.get(opts, :rate, @default_rate),
       burst: Keyword.get(opts, :burst, @default_burst)}

    case DynamicSupervisor.start_child(ThrottleEx.BucketSupervisor, spec) do
      {:ok, pid} ->
        {:ok, pid}

      {:error, {:already_started, pid}} ->
        if Process.alive?(pid) do
          {:ok, pid}
        else
          # Registry has not processed the DOWN for the dead bucket yet.
          Process.sleep(1)
          start_bucket(bucket, opts)
        end

      {:error, reason} ->
        {:error, reason}
    end
  end
end
