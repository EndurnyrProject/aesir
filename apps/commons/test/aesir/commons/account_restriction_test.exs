defmodule Aesir.Commons.AccountRestrictionTest do
  use Aesir.DataCase, async: true

  import Aesir.Factory

  alias Aesir.Commons.Auth

  @now ~N[2026-01-01 00:00:00]
  defp restrict(name, op), do: Auth.restrict_account(name, op, @now, fn _ -> :ok end)

  test "offline character changes only the authorized account field" do
    c = insert(:character, name: "Two Words")
    assert {:error, {:not_found, nil}} = restrict("Two%", :block)

    assert {:error, {:higher_rank, _}} =
             Auth.restrict_account(c.name, :block, @now, fn 0 -> {:error, :higher_rank} end)

    assert {:ok, %{state: 0, unban_time: ~N[2026-01-01 01:00:00]}} =
             restrict(c.name, {:ban, 3600})

    assert {:ok, %{state: 5}} = restrict(c.name, :block)
    assert {:ok, %{outcome: :unchanged}} = restrict(c.name, :block)
    assert {:ok, %{state: 5, unban_time: nil}} = restrict(c.name, :unban)
    assert {:ok, %{state: 0}} = restrict(c.name, :unblock)
  end

  test "protected states cannot be replaced and expired timers start over" do
    c =
      insert(:character,
        name: "12345",
        account: build(:account, state: 2, unban_time: ~N[2020-01-01 00:00:00])
      )

    for op <- [:block, :unblock],
        do: assert({:error, {:conflicting_state, _}} = restrict(c.name, op))

    assert {:error, {:invalid_duration, _}} = restrict(c.name, {:ban, 0})
    assert {:ok, %{state: 2, unban_time: ~N[2026-01-01 00:00:10]}} = restrict(c.name, {:ban, 10})
    assert {:ok, %{state: 2}} = restrict(c.name, :unban)
  end

  test "a failed transaction is not reported as a successful block" do
    c = insert(:character)

    assert {:error, {:persistence_failed, _}} =
             Auth.restrict_account(c.name, :block, @now, fn _ -> Repo.query!("SELECT 1 / 0") end)
  end

  test "extensions preserve both deltas" do
    c = insert(:character, account: build(:account, unban_time: ~N[2026-01-01 00:01:00]))

    assert {:ok, _} = restrict(c.name, {:ban, 60})
    assert {:ok, _} = restrict(c.name, {:ban, 120})
    assert Auth.get_account!(c.account_id).unban_time == ~N[2026-01-01 00:04:00]
  end
end
