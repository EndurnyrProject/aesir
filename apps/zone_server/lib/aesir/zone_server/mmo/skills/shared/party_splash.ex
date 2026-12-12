defmodule Aesir.ZoneServer.Mmo.Skills.Shared.PartySplash do
  @moduledoc """
  Same-map party member selection for renewal and pre-renewal area buffs: the
  living members in range that the caster can buff as party members
  (`Targeting.cash_party_recipient?/2`), so never an invincible or invisible
  player, and nobody but the caster on a versus map that disables parties.

  In a party the caster is one of the members and passes the same check, so a
  caster whose account group bans it from acting on players buffs nobody,
  itself included. Without a party the caster buffs itself unchecked.
  """

  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @area_size 14

  @doc """
  Starts `definition`'s status with `params` on the caster (when included) and
  every nearby member within its splash radius.

  Each recipient's effect shows before its status starts and always as a
  success, and only for a recipient within the area size (14 cells) of the
  caster: a member farther out still gets the status, without an effect.
  """
  @spec buff(PlayerState.t(), Definition.t(), pos_integer(), keyword()) :: :ok
  def buff(caster, definition, level, params) do
    if caster_included?(caster) do
      Effect.show(caster, :self, level, definition)
      StatusInterpreter.apply_status(:player, caster.character_id, definition.status, params)
    end

    caster
    |> nearby_members(definition.splash_radius)
    |> Enum.each(fn member ->
      if Geometry.in_tile_range?(caster.x, caster.y, member.x, member.y, @area_size),
        do: Effect.show(caster, {:unit, {:player, member.character_id}}, level, definition)

      StatusInterpreter.apply_status(:player, member.character_id, definition.status, params)
    end)
  end

  @doc """
  Whether the caster's own application runs: always without a party, and in a
  party only when the caster can buff itself as a party member.
  """
  @spec caster_included?(PlayerState.t()) :: boolean()
  def caster_included?(caster) do
    Map.get(caster, :party_id, 0) == 0 or Targeting.cash_party_recipient?(caster, caster)
  end

  @doc """
  Returns the online, living party members within tile range that the caster can
  buff as party members, excluding the caster.
  """
  @spec nearby_member_ids(PlayerState.t(), non_neg_integer()) :: [integer()]
  def nearby_member_ids(caster, radius),
    do: caster |> nearby_members(radius) |> Enum.map(& &1.character_id)

  defp nearby_members(caster, radius) do
    with party_id when party_id != 0 <- Map.get(caster, :party_id, 0),
         {:ok, party} <- PartyManager.get(party_id) do
      party
      |> PartyState.online_members()
      |> Enum.reject(&(&1.char_id == caster.character_id))
      |> Enum.flat_map(&nearby(&1.char_id, caster, radius))
    else
      _ -> []
    end
  end

  defp nearby(id, caster, radius) do
    with {:ok, {_module, member, _pid}} <- UnitRegistry.get_unit(:player, id),
         true <-
           member.map_name == caster.map_name and Unit.living?(member) and
             Targeting.cash_party_recipient?(caster, member) and
             Geometry.in_tile_range?(caster.x, caster.y, member.x, member.y, radius) do
      [member]
    else
      _excluded -> []
    end
  end
end
