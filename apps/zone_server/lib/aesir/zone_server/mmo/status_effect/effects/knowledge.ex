defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Knowledge do
  @moduledoc "Knowledge can outlast its timer on a designated map. Crossing maps rearms it."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_knowledge,
    no_dispel: false,
    no_clear_buff: false,
    calc_flags: [:all],
    target_types: [:player]

  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.UnitRegistry
  @duration 600_000

  @doc "Starts only at login, before the initial weight snapshot."
  @spec login(PlayerState.t()) :: :ok
  def login(player) do
    level = Stats.skill_level(player.stats, 443)

    if level > 0 and marked?(player) do
      Interpreter.apply_status(:player, player.character_id, :sc_knowledge,
        val1: level,
        duration: @duration,
        caster_id: player.character_id,
        source_type: :player
      )
    end

    :ok
  end

  @doc "Rearms a held effect without granting it on entry."
  @spec warp(pos_integer()) :: :ok
  def warp(id) do
    if held = StatusStorage.get_status(:player, id, :sc_knowledge) do
      now = System.monotonic_time(:millisecond)

      Interpreter.restart_status_if_current(:player, id, :sc_knowledge, held, %{
        held
        | generation: StatusEntry.next_generation(),
          started_at: now,
          expires_at: now + @duration
      })
    end

    :ok
  end

  @impl true
  def on_run_out({:player, id}, entry) do
    with {:ok, {_, player, _}} <- UnitRegistry.get_unit(:player, id),
         true <- marked?(player),
         true <-
           Interpreter.restart_status_if_current(:player, id, :sc_knowledge, entry, %{
             entry
             | expires_at: nil
           }) do
      :renewed
    else
      _ -> :end
    end
  end

  defp marked?(player),
    do:
      Enum.any?(
        [:sun, :moon, :star],
        &StarGladiator.marked?(player.star_gladiator, &1, player.map_name)
      )
end
