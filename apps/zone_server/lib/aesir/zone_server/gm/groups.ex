defmodule Aesir.ZoneServer.Gm.Groups do
  @moduledoc "Command policy for an account group in the active game mode."

  alias Aesir.ZoneServer.Mmo.Skill.PortalAccess

  @enforce_keys [:id, :name, :level, :log_commands, :all_commands, :commands, :char_commands]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: non_neg_integer(),
          name: String.t(),
          level: non_neg_integer(),
          log_commands: boolean(),
          all_commands: boolean(),
          commands: [String.t()],
          char_commands: [String.t()]
        }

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
