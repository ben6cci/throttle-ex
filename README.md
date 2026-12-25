# throttle-ex

A small token bucket rate limiter for Elixir, backed by one supervised `GenServer` per bucket.

## Why

Rate limiting is best kept close to the resource it protects, and on the BEAM that means a
process with an explicit owner. `throttle-ex` gives each bucket its own process under a
`DynamicSupervisor`, so a hot bucket cannot block or crash its neighbours and the failure
semantics are easy to reason about.

## Install

```elixir
def deps do
  [
    {:throttle_ex, git: "https://github.com/ben6cci/throttle-ex.git"}
  ]
end
```

```console
mix deps.get
```

The library starts its own `ThrottleEx.Application`; no configuration is required.

## Usage

```elixir
case ThrottleEx.check(:login, rate: 5, burst: 10) do
  {:ok, remaining} ->
    # request is allowed, `remaining` whole tokens are left in the bucket
    remaining

  {:error, {:rate_limited, retry_after_ms}} ->
    # request is rejected; wait at least `retry_after_ms` before retrying
    retry_after_ms
end
```

Options are read when a bucket is created; later calls reuse the existing bucket:

- `:rate` - tokens added per second (default `10`)
- `:burst` - bucket capacity in tokens (default `10`)
- `:cost` - tokens consumed by this call (default `1`)

A bucket starts full (`:burst` tokens). Tokens refill lazily on each `check/2` call using
`System.monotonic_time/1`, capped at `:burst`. Rejected calls still receive the tokens
accrued since the previous call.

## Supervision strategy and failure semantics

`ThrottleEx.Application` starts a single top-level supervisor with two children:

- `ThrottleEx.Registry` (unique keys) - maps bucket keys to their `GenServer` pids.
- `ThrottleEx.BucketSupervisor` (`DynamicSupervisor`) - owns every bucket process.

Each `ThrottleEx.Bucket` child is started with `restart: :temporary` and registered via
`{:via, Registry, {ThrottleEx.Registry, key}}`. Consequences:

- A crashed bucket is **not** restarted. The next `check/2` for that key starts a new,
  full bucket. Bucket state is soft state and is lost on crash; the limiter fails open
  rather than locking clients out.
- Concurrent first checks for the same key race safely: the loser observes
  `{:already_started, pid}` and calls the winning process.
- Invalid options (`rate <= 0`, non-positive `burst`) raise `ArgumentError` inside the
  bucket's `init/1`; `check/2` returns `{:error, reason}` and other buckets keep serving.
- `ThrottleEx.bucket_pid/1` returns `{:error, :not_found}` for keys without a live
  bucket. A check that races with bucket termination retries once against a fresh bucket.

Buckets otherwise live until the application stops. For high-cardinality keys, add the
opt-in sweeper to reclaim idle buckets:

```elixir
children = [
  {ThrottleEx.Sweeper, ttl_ms: 60_000, interval_ms: 5_000}
]
```

Every `interval_ms` it stops buckets idle for at least `ttl_ms` with a normal
`GenServer.stop/2`. A later check for a swept key creates a fresh, full bucket.

## Layout

```
lib/throttle_ex.ex              public API and lazy bucket creation
lib/throttle_ex/application.ex  top-level supervisor (Registry + DynamicSupervisor)
lib/throttle_ex/bucket.ex       GenServer holding one token bucket
lib/throttle_ex/sweeper.ex      periodic cleanup of idle buckets
test/                           ExUnit tests for burst, refill, costs and sweeping
```

## License

MIT - see [LICENSE](LICENSE).
