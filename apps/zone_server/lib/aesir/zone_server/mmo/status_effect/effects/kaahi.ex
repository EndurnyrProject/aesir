defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Kaahi do
  @moduledoc """
  Kaahi (SC_KAAHI), the healing Kaahi (SL_KAAHI) gives its target, in both modes.

  `val2` is the most HP a swing heals, 200 per level, and `val3` its SP cost, 5
  per level. Each normal attack aimed at a holder below its maximum HP heals it
  before the hit is calculated, whether the attack then hits or misses and once
  for both hands. The holder pays the whole cost even when it misses less HP than
  a heal gives, and gets nothing when it cannot pay it all. Frenzy takes the SP
  and refuses the HP. A monster holder has no SP to pay and heals for free.

  The payment ends nothing and interrupts nothing: it is no damage. Skills, the
  skill attacks that replace a swing and the swings a holder intercepts never
  reach it. A recast replaces the held one, whatever its level.

  The attacker's process tells the holder's session, which settles it
  (`settle/3`). The damage of the same swing leaves the same process later, so
  the holder is always healed first.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_kaahi,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    flags: [:no_clearance],
    properties: [:buff],
    no_save: true,
    end_on_start: [:sc_kaahi],
    icon: :kaahi

  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.EnergyCoat
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @impl true
  def on_apply(_target, %{val1: level} = instance, _context),
    do: {:ok, %{instance | val2: 200 * level, val3: 5 * level}}

  @impl true
  def before_normal_hit({type, id} = holder, entry, _context) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, state, pid}} -> notify(holder, state, pid, entry)
      {:error, :not_found} -> :ok
    end
  end

  # The payment comes out of the SP Energy Coat reads for this same swing.
  defp notify({:player, id}, %{stats: %{current_state: vitals, derived_stats: max}}, pid, entry) do
    cost = entry.val3
    pays? = vitals.hp > 0 and vitals.hp < max.max_hp
    coat = if pays?, do: EnergyCoat.reserve(id, cost, vitals)
    PlayerSession.kaahi(pid, entry.generation, coat && {coat, cost})
  end

  defp notify({:mob, _id}, _state, pid, entry), do: MobSession.heal(pid, entry.val2)

  defp notify({:homunculus, gid}, _state, pid, entry),
    do: GenServer.cast(pid, {:homunculus, {:kaahi, gid, entry.generation}})

  @doc """
  Decides one swing in its holder's session: the SP it leaves and the HP it
  heals, 0 under Frenzy, or `:unpaid` when it changes nothing (full HP, too
  little SP, a dead holder, or a `generation` no longer held).
  """
  @spec settle(Ref.t(), pos_integer(), %{
          hp: integer(),
          max_hp: integer(),
          sp: integer()
        }) :: {:paid, non_neg_integer(), non_neg_integer()} | :unpaid
  def settle({type, id}, generation, %{hp: hp, max_hp: max_hp, sp: sp})
      when hp > 0 and hp < max_hp do
    case StatusStorage.get_status(type, id, :sc_kaahi) do
      %StatusEntry{generation: ^generation, val2: heal, val3: cost} when sp >= cost ->
        refused? = DamageApplication.heal_refused?(type, id)
        {:paid, sp - cost, if(refused?, do: 0, else: min(heal, max_hp - hp))}

      _short_or_stale ->
        :unpaid
    end
  end

  def settle(_holder, _generation, _vitals), do: :unpaid
end
