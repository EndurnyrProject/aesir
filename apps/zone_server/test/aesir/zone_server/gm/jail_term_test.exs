defmodule Aesir.ZoneServer.Gm.JailTermTest do
  use ExUnit.Case, async: true
  alias Aesir.ZoneServer.Gm.JailTerm

  @now ~N[2024-01-15 12:00:00]
  @indefinite 2_147_483_647

  test "only finite sentences accumulate signed minutes" do
    assert {:ok, @indefinite} = JailTerm.change(nil, :jail)
    assert {:error, :already_jailed} = JailTerm.change(10, :jail)
    assert {:error, :not_jailed} = JailTerm.change(nil, :unjail)
    assert {:ok, 0} = JailTerm.change(@indefinite, :unjail)

    for current <- [nil, @indefinite] do
      assert {:error, :invalid_duration} = JailTerm.change(current, {:jailfor, -1})
      assert {:ok, 10} = JailTerm.change(current, {:jailfor, 10})
    end

    assert {:ok, 15} = JailTerm.change(10, {:jailfor, 5})
    assert {:ok, 5} = JailTerm.change(10, {:jailfor, -5})
    assert {:ok, 0} = JailTerm.change(10, {:jailfor, -10})
    assert {:ok, 0} = JailTerm.change(10, {:jailfor, -11})
    assert {:error, :invalid_duration} = JailTerm.change(1, {:jailfor, 35_791_394})
    assert {:error, :invalid_duration} = JailTerm.change(1, {:jailfor, @indefinite - 1})
  end

  test "only a finite term has a projected server-local release" do
    assert {:error, "You are not in jail."} = JailTerm.notice(nil, @now)
    assert {:error, unknown} = JailTerm.notice(0, @now)
    assert unknown =~ "unknown"
    assert {:ok, indefinite} = JailTerm.notice(@indefinite, @now)
    assert indefinite =~ "indefinitely"

    assert {:ok, term} = JailTerm.notice(569_779, @now)
    assert term =~ "1y 1mo 0d 0h 1min"
    assert {:ok, short} = JailTerm.notice(30, @now)
    local = :calendar.universal_time_to_local_time({{2024, 1, 15}, {12, 30, 0}})
    assert short =~ Calendar.strftime(NaiveDateTime.from_erl!(local), "%Y-%m-%d %H:%M")
  end

  test "truncate only the signed total, and reject sub-minute adjustments" do
    for token <- [
          "59s",
          "-59s",
          "1mn-1n",
          String.duplicate("9", 254) <> "s",
          String.duplicate("x", 254) <> "1n"
        ] do
      assert {:error, :invalid_duration} = JailTerm.minutes(token, @now)
    end

    for seconds <- [-119, -60, 60, 119] do
      assert JailTerm.minutes("#{seconds}s", @now) == {:ok, if(seconds < 0, do: -1, else: 1)}
    end

    assert {:ok, 1} = JailTerm.minutes(String.duplicate("x", 253) <> "1n", @now)
    assert {:ok, 44_641} = JailTerm.minutes("1m+2mn-1n", @now)
  end
end
