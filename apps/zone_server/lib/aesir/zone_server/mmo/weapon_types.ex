defmodule Aesir.ZoneServer.Mmo.WeaponTypes do
  @moduledoc """
  Weapon type definitions
  """

  @weapon_types %{
    fist: 0,
    dagger: 1,
    one_handed_sword: 2,
    two_handed_sword: 3,
    one_handed_spear: 4,
    two_handed_spear: 5,
    one_handed_axe: 6,
    two_handed_axe: 7,
    mace: 8,
    two_handed_mace: 9,
    staff: 10,
    bow: 11,
    knuckle: 12,
    musical: 13,
    whip: 14,
    book: 15,
    katar: 16,
    revolver: 17,
    rifle: 18,
    gatling: 19,
    shotgun: 20,
    grenade: 21,
    huuma: 22,
    two_handed_staff: 23,
    # MAX_WEAPON_TYPE used for shield penalties
    shield: 24
  }

  # A pair missing here takes its right-hand weapon's id.
  @dual_wield_ids %{
    [:dagger, :dagger] => 25,
    [:one_handed_sword, :one_handed_sword] => 26,
    [:one_handed_axe, :one_handed_axe] => 27,
    [:dagger, :one_handed_sword] => 28,
    [:dagger, :one_handed_axe] => 29,
    [:one_handed_axe, :one_handed_sword] => 30
  }

  @weapon_atoms_to_ids @weapon_types
  @weapon_ids_to_atoms Map.new(@weapon_types, fn {k, v} -> {v, k} end)

  @doc """
  Get weapon type atom from weapon ID.
  """
  @spec get_weapon_atom(integer()) :: atom()
  def get_weapon_atom(weapon_id) when is_integer(weapon_id) do
    Map.get(@weapon_ids_to_atoms, weapon_id, :fist)
  end

  @doc """
  Get weapon ID from weapon type atom.
  """
  @spec get_weapon_id(atom()) :: integer()
  def get_weapon_id(weapon_atom) when is_atom(weapon_atom) do
    Map.get(@weapon_atoms_to_ids, weapon_atom, 0)
  end

  @doc """
  Get the ID of the weapons wielded together, right hand first (as
  `Stats.wielded_weapon_types/1` lists them): a pair of daggers, one-handed
  swords or one-handed axes has an ID of its own, whichever hand holds which.
  """
  @spec get_wielded_id([atom()]) :: integer()
  def get_wielded_id([right | _] = weapons) do
    Map.get_lazy(@dual_wield_ids, Enum.sort(weapons), fn -> get_weapon_id(right) end)
  end

  @doc """
  Check if weapon is ranged.
  """
  @spec is_ranged?(integer() | atom()) :: boolean()
  def is_ranged?(weapon) when is_integer(weapon) do
    # bow, musical, whip, guns
    weapon in [11, 13, 14, 17, 18, 19, 20, 21]
  end

  def is_ranged?(weapon) when is_atom(weapon) do
    weapon in [:bow, :musical, :whip, :revolver, :rifle, :gatling, :shotgun, :grenade]
  end

  @doc """
  Returns true if weapons of the given type require ammunition (arrows or bullets).

  Ammo-consuming types: bow, revolver, rifle, gatling, shotgun, grenade.
  Whip and musical are ranged but do not require ammo.
  """
  @spec requires_ammo?(integer() | atom()) :: boolean()
  def requires_ammo?(weapon) when is_integer(weapon) do
    weapon |> get_weapon_atom() |> requires_ammo?()
  end

  def requires_ammo?(weapon) when is_atom(weapon) do
    weapon in [:bow, :revolver, :rifle, :gatling, :shotgun, :grenade]
  end

  @doc "Returns the ammunition subtypes used by the weapon in the given game mode."
  @spec ammo_subtypes_for(atom(), :renewal | :pre_renewal) :: [atom()]
  def ammo_subtypes_for(weapon, _mode) when weapon in [:bow, :musical, :whip], do: [:arrow]

  def ammo_subtypes_for(weapon, _mode) when weapon in [:revolver, :rifle, :gatling, :shotgun],
    do: [:bullet]

  def ammo_subtypes_for(:grenade, :renewal), do: [:bullet]
  def ammo_subtypes_for(:grenade, :pre_renewal), do: [:grenade]
  def ammo_subtypes_for(_weapon, _mode), do: []

  @doc "Returns whether normal attacks with this weapon are long-range."
  @spec long_range_attack?(integer() | atom()) :: boolean()
  def long_range_attack?(weapon), do: requires_ammo?(weapon)

  @doc """
  Get the attack range for a weapon type.

  - Melee weapons: 1 cell
  - Spears/Polearms: 2 cells
  - Ranged weapons: 9+ cells
  """
  @spec get_attack_range(integer() | atom()) :: integer()
  def get_attack_range(weapon) when is_integer(weapon) do
    cond do
      # Spears have extended melee range
      # one_handed_spear, two_handed_spear
      weapon in [4, 5] -> 2
      # Ranged weapons have long range
      is_ranged?(weapon) -> 9
      # All other melee weapons
      true -> 1
    end
  end

  def get_attack_range(weapon) when is_atom(weapon) do
    cond do
      # Spears have extended melee range
      weapon in [:one_handed_spear, :two_handed_spear] -> 2
      # Ranged weapons have long range
      is_ranged?(weapon) -> 9
      # All other melee weapons
      true -> 1
    end
  end
end
