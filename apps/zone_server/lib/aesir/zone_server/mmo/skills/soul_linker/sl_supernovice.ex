defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlSupernovice do
  @moduledoc "Links a Super Novice with a 1% chance to erase a non-zero death count."

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.SpiritLink
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Unit.Player.DieCounter
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.UnitRegistry

  use Aesir.ZoneServer.Mmo.Skill.SpiritLink,
    id: SoulLink.skill_id(:super_novice),
    name: :sl_supernovice,
    display_name: "Spirit of the Supernovice"

  @impl Active
  def cast(caster, target, level, definition) do
    with {:ok, caster} <- SpiritLink.cast(caster, target, level, definition) do
      maybe_clear_death_count(Active.target_unit_ref(caster, target))
      SpiritLink.grant_esma_ready(caster, level)
      {:ok, caster}
    end
  end

  defp maybe_clear_death_count({:player, id}) do
    with {:ok, {_module, snapshot, pid}} when is_pid(pid) <- UnitRegistry.get_unit(:player, id),
         true <- DieCounter.count(snapshot) > 0,
         true <- Resistance.roll_success(1) do
      PlayerSession.clear_death_count(pid)
    else
      _ -> :ok
    end
  end

  defp maybe_clear_death_count(_target), do: :ok
end
