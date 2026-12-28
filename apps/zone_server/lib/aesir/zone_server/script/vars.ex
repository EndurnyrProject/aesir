defmodule Aesir.ZoneServer.Script.Vars do
  @moduledoc """
  Backing stores for the script variable scopes that live outside a single
  player's state (rAthena `$`, `$@`, `#`/`##`, `.`).

  Char-scoped vars (`.@`, `@`, plain) live on `PlayerState` and route through
  the player session; the scopes here are shared and are read/written directly
  from the running interaction:

  - **`$` server permanent** — Postgres write/read-through
    (`Aesir.Commons.Models.ServerVariable`). Cluster-wide via the shared DB.
  - **`$@` server temp** — a node-local ETS table, cleared on restart
    (matching rAthena's per-server-process temp globals).
  - **`#`/`##` account** — Postgres write/read-through
    (`Aesir.Commons.Models.AccountVariable`), keyed by `{account_id, name}`
    where `name` carries the scope sigil.
  - **`.` NPC** — a node-local ETS table keyed by `{npc_source, name}`, where
    `npc_source` is the NPC module tag from `Ctx.source`. Server-lifetime,
    shared across every placement of that script, never persisted.

  Values are jsonb-wrapped as `%{"v" => value}` at the DB boundary so a bare
  integer or string round trips through one column; ETS holds the raw value.
  """

  alias Aesir.Commons.Models.AccountVariable
  alias Aesir.Commons.Models.ServerVariable
  alias Aesir.Repo
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Script.Ctx

  @doc "Reads the `$` server permanent variable `name`, or `default` if unset."
  @spec get_server(String.t(), term()) :: term()
  def get_server(name, default) do
    case Repo.get(ServerVariable, name) do
      %ServerVariable{value: %{"v" => value}} -> value
      _ -> default
    end
  end

  @doc "Upserts the `$` server permanent variable `name` to `value`."
  @spec put_server(String.t(), term()) :: :ok
  def put_server(name, value) do
    %ServerVariable{}
    |> ServerVariable.changeset(%{name: name, value: %{"v" => value}})
    |> Repo.insert!(on_conflict: {:replace, [:value]}, conflict_target: :name)

    :ok
  end

  @doc "Reads the `$@` server temp variable `name`, or `default` if unset."
  @spec get_server_temp(String.t(), term()) :: term()
  def get_server_temp(name, default) do
    case :ets.lookup(EtsTable.table_for(:server_temp_vars), name) do
      [{^name, value}] -> value
      [] -> default
    end
  end

  @doc "Sets the `$@` server temp variable `name` to `value`."
  @spec put_server_temp(String.t(), term()) :: :ok
  def put_server_temp(name, value) do
    :ets.insert(EtsTable.table_for(:server_temp_vars), {name, value})
    :ok
  end

  @doc "Reads account variable `name` for `account_id`, or `default` if unset."
  @spec get_account(integer(), String.t(), term()) :: term()
  def get_account(account_id, name, default) do
    case Repo.get_by(AccountVariable, account_id: account_id, name: name) do
      %AccountVariable{value: %{"v" => value}} -> value
      _ -> default
    end
  end

  @doc "Upserts account variable `name` for `account_id` to `value`."
  @spec put_account(integer(), String.t(), term()) :: :ok
  def put_account(account_id, name, value) do
    %AccountVariable{}
    |> AccountVariable.changeset(%{account_id: account_id, name: name, value: %{"v" => value}})
    |> Repo.insert!(on_conflict: {:replace, [:value]}, conflict_target: [:account_id, :name])

    :ok
  end

  @doc "Reads the `.` NPC variable `name` for `source`, or `default` if unset."
  @spec get_npc(Ctx.source(), String.t(), term()) :: term()
  def get_npc(source, name, default) do
    case :ets.lookup(EtsTable.table_for(:npc_vars), {source, name}) do
      [{_key, value}] -> value
      [] -> default
    end
  end

  @doc "Sets the `.` NPC variable `name` for `source` to `value`."
  @spec put_npc(Ctx.source(), String.t(), term()) :: :ok
  def put_npc(source, name, value) do
    :ets.insert(EtsTable.table_for(:npc_vars), {{source, name}, value})
    :ok
  end

  @doc "Removes every `.` variable of one NPC source."
  @spec clear_npc(Ctx.source()) :: :ok
  def clear_npc(source) do
    :ets.match_delete(EtsTable.table_for(:npc_vars), {{source, :_}, :_})
    :ok
  end

  @typedoc "A scope recognized by `parse_name/1`."
  @type scope ::
          :server
          | :server_temp
          | :account
          | :account_global
          | :npc
          | :local
          | :temp
          | :char
          | :instance

  @doc """
  Parses a runtime-constructed variable name — the string argument of rAthena
  `getd`/`setd` — into `{scope, key, index}`.

  The name carries its scope sigil (`$`, `$@`, `#`, `##`, `.`, `.@`, `@`, `'`,
  or none for a permanent char var) and an optional trailing `[N]` array
  element. `key` is the store key in the same shape the static transpiler
  uses (`scope_var_key`): server/temp/npc keys drop the sigil, account keys
  keep `#`/`##`, and the trailing `$` of a string var is preserved.
  `index` is the parsed array element, or `nil` when the name has no `[N]`
  (whole-var access).
  """
  @spec parse_name(String.t()) :: {scope(), String.t(), integer() | nil}
  def parse_name(name) when is_binary(name) do
    {base, index} = split_index(name)
    {scope_key(base), scope_name(base), index}
  end

  @spec split_index(String.t()) :: {String.t(), integer() | nil}
  defp split_index(name) do
    case String.split(name, "[", parts: 2) do
      [base, index] -> {base, parse_index(index)}
      [base] -> {base, nil}
    end
  end

  defp parse_index(index) do
    case index |> String.trim_trailing("]") |> Integer.parse() do
      {value, _rest} -> value
      :error -> 0
    end
  end

  defp scope_key("$@" <> _), do: :server_temp
  defp scope_key("##" <> _), do: :account_global
  defp scope_key("#" <> _), do: :account
  defp scope_key(".@" <> _), do: :local
  defp scope_key("." <> _), do: :npc
  defp scope_key("@" <> _), do: :temp
  defp scope_key("'" <> _), do: :instance
  defp scope_key("$" <> _), do: :server
  defp scope_key(_), do: :char

  defp scope_name("$@" <> rest), do: rest
  defp scope_name("$" <> rest), do: rest
  defp scope_name("##" <> rest), do: "##" <> rest
  defp scope_name("#" <> rest), do: "#" <> rest
  defp scope_name(".@" <> rest), do: rest
  defp scope_name("." <> rest), do: rest
  defp scope_name("@" <> rest), do: rest
  defp scope_name("'" <> rest), do: rest
  defp scope_name(name), do: name
end
