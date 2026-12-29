defmodule Mix.Tasks.Aesir.Account.Group do
  @moduledoc """
  Assigns one login name (not a character) to a group in the active game mode.

      mix aesir.account.group event_gm 4
      mix aesir.account.group moderator 10
      mix aesir.account.group operator 99
      mix aesir.account.group event_gm 0

  Group 0 revokes staff membership with the default policy. Membership also
  affects trade, combat and warp access. Numeric GM levels grant nothing.

  Before rollout, close traffic, audit existing group IDs and record original
  memberships. Verify the operator account and deploy the same server version
  and generated policy on every node. Assign staff, then smoke-test both staff
  and ordinary-player access before reopening. To roll back, restore recorded
  memberships and the previous version and data on every node.
  """
  @shortdoc "Assigns an account group by login name"
  use Mix.Task

  alias Aesir.Commons.Auth
  alias Aesir.Repo
  alias Aesir.ZoneServer.Gm.Groups

  @requirements ["compile"]

  @impl true
  def run([userid, raw]) do
    with true <- Regex.match?(~r/\A[0-9]+\z/, raw),
         {:ok, group} <- Groups.fetch(String.to_integer(raw)) do
      with_repo(userid, group.id)
    else
      _ -> Mix.raise("Invalid or unknown group ID")
    end
  end

  def run(_args), do: Mix.raise("Usage: mix aesir.account.group <userid> <group_id>")

  defp with_repo(userid, id) do
    case Ecto.Migrator.with_repo(Repo, fn _repo -> assign(userid, id) end) do
      {:ok, :ok, _apps} -> :ok
      {:error, _reason} -> Mix.raise("Cannot start account repository")
    end
  end

  defp assign(userid, id) do
    account = Auth.get_account_by_userid(userid) || Mix.raise("Unknown account")

    if account.group_id == id do
      Mix.shell().info("Account #{account.id}: group #{id} unchanged")
    else
      case Auth.assign_group(account, id) do
        {:ok, _} -> Mix.shell().info("Account #{account.id}: group #{account.group_id} -> #{id}")
        {:error, _} -> Mix.raise("Could not assign group to account #{account.id}")
      end
    end
  end
end
