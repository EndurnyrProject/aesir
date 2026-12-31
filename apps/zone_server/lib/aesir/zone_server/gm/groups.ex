defmodule Aesir.ZoneServer.Gm.Groups do
  @moduledoc "Command policy for an account group in the active game mode."

  alias Aesir.ZoneServer.Mmo.Skill.PortalAccess

  use TypedStruct

  typedstruct enforce: true do
    field :id, non_neg_integer()
    field :name, String.t()
    field :level, non_neg_integer()
    field :log_commands, boolean()
    field :all_commands, boolean()
    field :any_warp, boolean() | nil, enforce: false
    field :commands, [String.t()]
    field :char_commands, [String.t()]
  end

  @doc "Rejects incomplete policies, even if they grant all commands."
  @spec fetch(non_neg_integer()) :: {:ok, t()} | :error
  def fetch(id) do
    with {:ok, row} when is_map(row) <- PortalAccess.group(id),
         name when is_binary(name) <- row["name"],
         false <- String.trim(name) == "",
         level when is_integer(level) and level >= 0 <- row["level"],
         log when is_boolean(log) <- row["log_commands"],
         all when is_boolean(all) <- row["all_commands"],
         true <- valid_commands?(row["commands"]),
         true <- valid_commands?(row["char_commands"]) do
      {:ok,
       %__MODULE__{
         id: id,
         name: name,
         level: level,
         log_commands: log,
         all_commands: all,
         any_warp: if(is_boolean(row["any_warp"]), do: row["any_warp"]),
         commands: row["commands"],
         char_commands: row["char_commands"]
       }}
    else
      _ -> :error
    end
  end

  @doc "Checks a registered command's canonical name in the requested scope."
  @spec allowed?(t(), String.t(), :command | :char_command) :: boolean()
  def allowed?(group, name, :command), do: group.all_commands or name in group.commands
  def allowed?(group, name, :char_command), do: group.all_commands or name in group.char_commands

  defp valid_commands?(names) do
    is_list(names) and
      Enum.all?(names, &(is_binary(&1) and &1 != "" and &1 == String.downcase(&1)))
  end
end
