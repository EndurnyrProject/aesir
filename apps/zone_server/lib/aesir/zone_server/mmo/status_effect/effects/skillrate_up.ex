defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.SkillrateUp do
  @moduledoc "Friend raises the next matching activation chance for ten seconds."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_skillrate_up,
    no_dispel: false,
    no_clear_buff: false,
    target_types: [:player]

  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage

  @doc "The recipient holds one relative rate increase, keyed by skill."
  @spec grant(pos_integer(), :triple | :counter, 1..3) :: :ok
  def grant(id, kind, level) do
    skill =
      case kind do
        :triple -> 263
        :counter -> 419
      end

    Interpreter.apply_status(:player, id, :sc_skillrate_up,
      caster_id: id,
      source_type: :player,
      val1: skill,
      val2: 50 + 50 * level,
      duration: 10_000
    )

    :ok
  end

  @doc "Only the roll that removed this exact grant receives its increase."
  @spec consume(pos_integer() | nil, pos_integer(), non_neg_integer()) :: non_neg_integer()
  def consume(nil, _, chance), do: chance

  def consume(id, skill, chance) do
    with %StatusEntry{val1: ^skill, val2: rate} = held <-
           StatusStorage.get_status(:player, id, :sc_skillrate_up),
         false <- StatusEntry.expired?(held, System.monotonic_time(:millisecond)),
         true <- Interpreter.remove_status_if_current(:player, id, :sc_skillrate_up, held) do
      chance + div(chance * rate, 100)
    else
      _ -> chance
    end
  end
end
