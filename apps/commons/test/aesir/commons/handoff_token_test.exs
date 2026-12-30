defmodule Aesir.Commons.HandoffTokenTest do
  use ExUnit.Case, async: true

  alias Aesir.Commons.SessionManager

  setup do
    {:ok,
     account_id: create_account(),
     char_id: System.unique_integer([:positive]),
     handoff: %{from: self(), map: "geffen"}}
  end

  test "concurrent arrivals with one token get the handoff details once", %{
    account_id: account_id,
    char_id: char_id,
    handoff: handoff
  } do
    {:ok, token} = SessionManager.issue_zone_token(account_id, char_id, handoff)

    answers =
      1..20
      |> Enum.map(fn _ ->
        Task.async(fn -> SessionManager.consume_zone_token(account_id, char_id, token) end)
      end)
      |> Task.await_many()

    assert {[{:handoff, ^handoff}], refused} =
             Enum.split_with(answers, &match?({:handoff, _}, &1))

    assert Enum.uniq(refused) == [{:error, :invalid_zone_token}]
  end

  test "a refused arrival leaves the pending move usable", %{
    account_id: account_id,
    char_id: char_id,
    handoff: handoff
  } do
    other_account = create_account()
    {:ok, token} = SessionManager.issue_zone_token(account_id, char_id, handoff)
    {:ok, other_token} = SessionManager.issue_zone_token(other_account, char_id, handoff)

    for {account, char, attempt} <- [
          {account_id, char_id + 1, token},
          {account_id, char_id, other_token},
          {other_account, char_id, token}
        ] do
      assert {:error, :invalid_zone_token} =
               SessionManager.consume_zone_token(account, char, attempt)
    end

    assert {:handoff, ^handoff} = SessionManager.consume_zone_token(account_id, char_id, token)
  end

  test "a move cannot start or finish without an account session", %{
    account_id: account_id,
    char_id: char_id,
    handoff: handoff
  } do
    {:ok, token} = SessionManager.issue_zone_token(account_id, char_id, handoff)
    :ok = SessionManager.end_session(account_id)

    assert {:error, :session_not_found} =
             SessionManager.consume_zone_token(account_id, char_id, token)

    assert {:error, :session_not_found} =
             SessionManager.issue_zone_token(account_id, char_id, handoff)
  end

  test "old deadline cannot invalidate a newer selection", %{
    account_id: account_id,
    char_id: char_id,
    handoff: handoff
  } do
    {:ok, old} = SessionManager.issue_zone_token(account_id, char_id, handoff)
    {:ok, selected} = SessionManager.issue_zone_token(account_id, char_id)

    assert {:error, :invalid_zone_token} =
             SessionManager.consume_zone_token(account_id, char_id, old)

    assert :ok = SessionManager.consume_zone_token(account_id, char_id, selected)

    assert {:error, :invalid_zone_token} =
             SessionManager.consume_zone_token(account_id, char_id, selected)
  end

  defp create_account do
    account_id = System.unique_integer([:positive])
    on_exit(fn -> SessionManager.end_session(account_id) end)

    :ok =
      SessionManager.create_session(account_id, %{
        login_id1: 1,
        login_id2: 2,
        auth_code: 3,
        username: "Traveler"
      })

    account_id
  end
end
