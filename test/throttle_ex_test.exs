defmodule ThrottleExTest do
  use ExUnit.Case, async: false

  test "allows burst requests, then rate limits" do
    assert {:ok, 1} = ThrottleEx.check(:burst, rate: 1, burst: 2)
    assert {:ok, 0} = ThrottleEx.check(:burst, rate: 1, burst: 2)

    assert {:error, {:rate_limited, retry_after_ms}} =
             ThrottleEx.check(:burst, rate: 1, burst: 2)

    assert retry_after_ms > 0
  end

  test "refills tokens based on elapsed monotonic time" do
    assert {:ok, 0} = ThrottleEx.check(:refill, rate: 1000, burst: 1)
    assert {:error, {:rate_limited, _}} = ThrottleEx.check(:refill, rate: 1000, burst: 1)

    Process.sleep(10)
    assert {:ok, 0} = ThrottleEx.check(:refill, rate: 1000, burst: 1)
  end

  test "consumes the requested cost" do
    assert {:ok, 1} = ThrottleEx.check(:cost, rate: 1, burst: 3, cost: 2)
    assert {:error, {:rate_limited, _}} = ThrottleEx.check(:cost, rate: 1, burst: 3, cost: 2)
  end

  test "concurrent first checks share one bucket process" do
    results =
      1..20
      |> Task.async_stream(fn _ -> ThrottleEx.check(:concurrent, rate: 1, burst: 20) end)
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.all?(results, &match?({:ok, _}, &1))
    assert {:ok, pid} = ThrottleEx.bucket_pid(:concurrent)
    assert Process.alive?(pid)
  end

  test "bucket_pid returns :not_found for unknown keys" do
    assert {:error, :not_found} = ThrottleEx.bucket_pid(:missing)
  end
end
