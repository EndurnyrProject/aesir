defmodule Aesir.ZoneServer.Gm.DurationTest do
  use ExUnit.Case, async: true
  alias Aesir.ZoneServer.Gm.Duration

  @now ~N[2024-01-15 12:00:00]

  test "mixed signed units accumulate; unknown bytes and bare numbers are skipped" do
    assert {:ok, 81_000} = Duration.seconds("1d-2h30mn", @now)
    assert {:ok, -59} = Duration.seconds("0s1j-1d-1n+1s4x99", @now)
    assert {:ok, 0} = Duration.seconds("1h-60mn", @now)
  end

  test "month and year overflow carries excess days once using the starting offset" do
    assert {:ok, 2_678_400} = Duration.seconds("1m", ~N[2024-01-31 12:00:00])
    assert {:ok, 31_622_400} = Duration.seconds("+2y-1a", ~N[2024-02-29 12:00:00])
    assert {:ok, 86_400} = Duration.seconds("1d", ~N[2024-03-30 12:00:00])
  end

  test "overflow cannot wrap into a ban" do
    for token <- ["2147483648s", "99999999m", "-100y"] do
      assert {:error, :invalid_duration} = Duration.seconds(token, @now)
    end
  end
end
