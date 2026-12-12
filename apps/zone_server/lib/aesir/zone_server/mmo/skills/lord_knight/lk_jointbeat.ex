defmodule Aesir.ZoneServer.Mmo.Skills.LordKnight.LkJointbeat do
  @moduledoc """
  Vital Strike (LK_JOINTBEAT) strikes with a spear and applies one of six
  Joint Beat wounds on a connecting hit. Renewal and pre-renewal share the
  wound chances and ratios; their after-cast delay differs at level five. A
  broken neck doubles the whole ratio, its status ratio bonuses included.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 399,
    name: :lk_jointbeat,
    shows_own_effect: true,
    display_name: "Vital Strike",
    max_level: 10,
    duration2: List.duplicate(30_000, 10),
    target_type: :target_enemy,
    damage_type: :damage,
    range: 4,
    require_weapon: [:one_handed_spear, :two_handed_spear],
    sp_cost: [12, 12, 14, 14, 16, 16, 18, 18, 20, 20],
    after_cast_delay: [
      renewal: [800, 800, 800, 800, 1_000, 1_000, 1_000, 1_000, 1_000, 1_000],
      pre_renewal: [800, 800, 800, 800, 800, 1_000, 1_000, 1_000, 1_000, 1_000]
    ]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Jointbeat
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage

  @behaviour Active

  @impl Active
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, atom()}
  def cast(caster, {:unit, target_id}, level, definition) do
    with {:ok, target} <- Combat.resolve_combatant(target_id) do
      break = choose_break({target.unit_type, target.unit_id})

      case Combat.execute_skill_attack(caster, target_id,
             skill_id: definition.id,
             skill_level: level,
             skill_ratio: skill_ratio(level, break == Jointbeat.flag(:neck)),
             skip_crit: true,
             skip_range: true,
             report_hit: true
           ) do
        # The break follows the attack in the cast, for a hit that deals
        # damage (a Devotion-forwarded one included).
        {:ok, %{damage: damage}} when damage > 0 ->
          maybe_apply_break(caster, target, break, level)
          {:ok, caster}

        {:ok, _no_damage} ->
          {:ok, caster}

        {:error, _reason} = error ->
          error
      end
    end
  end

  defp skill_ratio(level, neck?) do
    {:running,
     fn running ->
       ratio = running + 10 * level - 50
       if neck?, do: ratio * 2, else: ratio
     end}
  end

  defp maybe_apply_break(caster, target, break, level) do
    # Per mille: the status roll takes ten times this per 10000.
    chance = 50 * (level + 1) - div(270 * DamageInputs.effective_stat(target, :str), 100)

    _ =
      Interpreter.apply_status(target.unit_type, target.unit_id, :sc_jointbeat,
        val1: level,
        val2: break,
        duration: 30_000,
        success_rate: chance / 10,
        caster_id: caster.__struct__.get_unit_id(caster),
        source_type: caster.__struct__.get_unit_type(caster)
      )

    :ok
  end

  @doc """
  Chooses one of the six breaks at random, as a bit; a target whose neck is
  already broken always takes the neck break again.
  """
  @spec choose_break({atom(), integer()}) :: pos_integer()
  def choose_break({unit_type, unit_id}) do
    break = Enum.random(Jointbeat.breaks())

    case StatusStorage.get_status(unit_type, unit_id, :sc_jointbeat) do
      %StatusEntry{val2: wounds} ->
        if Jointbeat.broken?(wounds, :neck), do: Jointbeat.flag(:neck), else: break

      nil ->
        break
    end
  end
end
