defmodule Aesir.ZoneServer.Mmo.Skills.Shared.PartySplash do
  @moduledoc """
  Same-map party member selection for renewal and pre-renewal area buffs: the
  living members in range, never an invincible player.

  In a party the caster is one of the members, so a caster whose account group
  bans it from acting on players buffs nobody, itself included. Without a party
  the caster buffs itself unchecked.
  """

  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.Combat.CombatPermissions
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc """
  Whether the caster's own application runs: always without a party, and in a
  party only when the caster's group does not ban it from acting on itself.
  """
  @spec caster_included?(PlayerState.t()) :: boolean()
  def caster_included?(caster) do
    ref = {:player, caster.character_id}
    Map.get(caster, :party_id, 0) == 0 or not CombatPermissions.blocked?(ref, ref)
  end

  @doc """
  Returns online, living, not invincible party members within tile range,
  excluding the caster and members the caster's group bans it from acting on.
  """
  @spec nearby_member_ids(PlayerState.t(), non_neg_integer()) :: [integer()]
  def nearby_member_ids(caster, radius) do
    with party_id when party_id != 0 <- Map.get(caster, :party_id, 0),
         {:ok, party} <- PartyManager.get(party_id) do
      party
      |> PartyState.online_members()
      |> Enum.reject(&(&1.char_id == caster.character_id))
      |> Enum.filter(&nearby?(&1.char_id, caster, radius))
      |> Enum.map(& &1.char_id)
    else
      _ -> []
    end
  end

  defp nearby?(id, caster, radius) do
    case UnitRegistry.get_unit(:player, id) do
      {:ok, {_module, member, _pid}} ->
        member.map_name == caster.map_name and Unit.living?(member) and
          not Invincibility.active?(member) and
          not CombatPermissions.blocked?({:player, caster.character_id}, {:player, id}) and
          Geometry.in_tile_range?(caster.x, caster.y, member.x, member.y, radius)

      {:error, :not_found} ->
        false
    end
  end
end
