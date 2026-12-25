defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Adrenaline2 do
  @moduledoc """
  Advanced Adrenaline Rush (SC_ADRENALINE2).

  Renewal: a flat +6 attack speed. Pre-renewal: a 30 percent attack speed rate for
  the Blacksmith's own cast (`val2`) and 20 percent otherwise. Ends the moment its
  holder wields a weapon outside the supported list: melee weapons, instruments,
  whips and books are allowed; bows, firearms, huuma shuriken and two-handed staves
  are not. Player starts are refused unless one wielded hand qualifies.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_adrenaline2,
    no_save: true,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    calc_flags: [:aspd, :aspd_rate],
    require_weapon: [
      :fist,
      :dagger,
      :one_handed_sword,
      :two_handed_sword,
      :one_handed_spear,
      :two_handed_spear,
      :one_handed_axe,
      :two_handed_axe,
      :mace,
      :two_handed_mace,
      :staff,
      :knuckle,
      :musical,
      :whip,
      :book,
      :katar
    ],
    conflicts_with: [:sc_quagmire, :sc_decreaseagi],
    icon: :adrenaline2

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Skill.PartyBuff
  alias Aesir.ZoneServer.Mmo.StatusEffect.Definition
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @impl true
  def modifiers(instance, _context) do
    case GameMode.mode() do
      :renewal -> %{aspd_fixed_max: 6}
      :pre_renewal -> %{aspd_rate_max: classic_rate(instance)}
    end
  end

  # `val2` is set when the Blacksmith cast it on themselves.
  defp classic_rate(%{val2: 1}), do: 30
  defp classic_rate(_instance), do: 20

  @impl true
  def overlap(target, held, incoming),
    do: Definition.self_cast_overlap(target, held, incoming)

  @impl true
  @spec on_apply(Definition.target(), StatusEntry.t(), map()) ::
          {:ok, StatusEntry.t()} | {:error, :wrong_weapon}
  def on_apply({:player, id}, instance, _context) do
    case UnitRegistry.get_unit(:player, id) do
      {:ok, {_, %PlayerState{stats: %{equipment: _}} = player, _}} ->
        if PartyBuff.wields_any?(player, metadata().require_weapon),
          do: {:ok, instance},
          else: {:error, :wrong_weapon}

      _ ->
        {:error, :wrong_weapon}
    end
  end

  def on_apply(_target, instance, _context), do: {:ok, instance}
end
