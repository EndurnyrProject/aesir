defmodule Aesir.ZoneServer.Mmo.StatusEffect.Cicada do
  @moduledoc """
  The Cicada block: the damage step after the blockers in which Cicada Skin
  Sheeding (`sc_utsusemi`) and Mirror Image (`sc_bunsinjyutsu`) evade a weapon
  hit that still deals damage, identical in renewal and pre-renewal.

  A weapon hit (`DamageShared.weapon_hit?/1`) whose skill does not ignore
  Cicada is evaded when the holder holds either status. Each held status loses
  one charge (`val2`), ending on its last. The evasion names the push a spent
  Cicada Skin Sheeding charge owes (its `val3` cells), which the settlement
  runs with `blow/4` after the hit's block-level procs: the holder plays the
  storm kick effect and its session pushes it away from the attacker's cell,
  starting from the cell it stands on then, so the pushes of several hits land
  one after the other. A hit without an equipment-proc spec (`:proc`) carries
  no attacker cell and is not pushed.

  One hit's spend of both statuses is a single claim per holder
  (`StatusStorage.with_claim/4`), each charge spent by compare-and-swap over a
  fresh read, so concurrent hits equal a serial order of those hits.
  """
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.StatusEffect.Notifications
  alias Aesir.ZoneServer.Mmo.StatusEffect.Removal
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.SpecialEffect

  @typedoc """
  An evaded hit, with the cells its spent Cicada Skin Sheeding charge pushes
  the holder, or nil when only Mirror Image was spent.
  """
  @type evasion :: {:evaded, non_neg_integer() | nil}

  @doc """
  Evades one hit for the holder when it qualifies and holds a charge, spending
  the charges: the `t:evasion/0`, or `:pass` to let the hit through untouched.
  """
  @spec evade(Unit.unit_type(), integer(), map()) :: :pass | evasion()
  def evade(unit_type, unit_id, hit_info) do
    if DamageShared.weapon_hit?(hit_info) and not ignores_cicada?(hit_info) do
      unit_type
      |> spend_both(unit_id)
      |> evasion()
    else
      :pass
    end
  end

  @doc """
  Runs the push an `evade/3` evasion owes, from the attacker's cell in the
  hit's equipment-proc spec: the storm kick effect, then the push request to
  the holder's session. Nothing for a Mirror Image evasion.
  """
  @spec blow(Unit.unit_type(), integer(), non_neg_integer() | nil, map()) :: :ok
  def blow(_unit_type, _unit_id, nil, _hit_info), do: :ok

  def blow(unit_type, unit_id, distance, hit_info) do
    :ok = SpecialEffect.play({unit_type, unit_id}, :stormkick4, :area)
    push(unit_type, unit_id, distance, hit_info)
    :ok
  end

  defp ignores_cicada?(%{skill_id: skill_id}) when is_integer(skill_id),
    do: match?({:ok, %{ignore_cicada: true}}, Catalog.by_id(skill_id))

  defp ignores_cicada?(_hit_info), do: false

  defp spend_both(unit_type, unit_id) do
    StatusStorage.with_claim(unit_type, unit_id, :cicada, fn ->
      {spend(unit_type, unit_id, :sc_utsusemi), spend(unit_type, unit_id, :sc_bunsinjyutsu)}
    end)
  end

  defp evasion({nil, nil}), do: :pass
  defp evasion({nil, _bunsin}), do: {:evaded, nil}
  defp evasion({%StatusEntry{val3: distance}, _bunsin}), do: {:evaded, distance}

  defp spend(unit_type, unit_id, status_id) do
    case StatusStorage.get_status(unit_type, unit_id, status_id) do
      nil ->
        nil

      %StatusEntry{val2: charges} = entry when charges <= 1 ->
        if Removal.remove_status_if_current(unit_type, unit_id, status_id, entry),
          do: entry,
          else: spend(unit_type, unit_id, status_id)

      %StatusEntry{val2: charges} = entry ->
        spent = %{entry | val2: charges - 1}

        if StatusStorage.replace_status_if_current(unit_type, unit_id, status_id, entry, spent) do
          Notifications.notify_mob_status_write(unit_type, unit_id, status_id, :apply)
          entry
        else
          spend(unit_type, unit_id, status_id)
        end
    end
  end

  defp push(
         unit_type,
         unit_id,
         distance,
         %{proc: %{attacker: %{position: {_x, _y} = from} = attacker}}
       ) do
    Knockback.request_blow(unit_type, unit_id, from, distance,
      source_boss?: Map.get(attacker, :class) == :boss
    )
  end

  defp push(_unit_type, _unit_id, _distance, _hit_info), do: :ok
end
