defmodule ThrottleEx.SweeperTest do
  use ExUnit.Case, async: false

  test "stops only buckets that have been idle longer than the ttl" do
    assert {:ok, 0} = ThrottleEx.check(:idle, rate: 1, burst: 1)
    assert {:ok, idle_pid} = ThrottleEx.bucket_pid(:idle)
    ref = Process.monitor(idle_pid)

    assert {:ok, 0} = ThrottleEx.check(:busy, rate: 1, burst: 1)
    assert {:ok, busy_pid} = ThrottleEx.bucket_pid(:busy)

    Process.sleep(25)
    assert {:ok, 0} = ThrottleEx.check(:busy, rate: 1000, burst: 1)

    ThrottleEx.Sweeper.sweep(20)

    assert_receive {:DOWN, ^ref, :process, ^idle_pid, :normal}, 500
    assert {:ok, ^busy_pid} = ThrottleEx.bucket_pid(:busy)
    assert {:error, :not_found} = ThrottleEx.bucket_pid(:idle)
  end

  test "a swept key starts a fresh full bucket on the next check" do
    assert {:ok, 0} = ThrottleEx.check(:swept, rate: 1, burst: 1)
    assert {:error, {:rate_limited, _}} = ThrottleEx.check(:swept, rate: 1, burst: 1)

    Process.sleep(5)
    ThrottleEx.Sweeper.sweep(1)

    assert {:error, :not_found} = ThrottleEx.bucket_pid(:swept)
    assert {:ok, 0} = ThrottleEx.check(:swept, rate: 1, burst: 1)
  end
end
