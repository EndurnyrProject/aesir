defmodule Aesir.ZoneServer.Mmo.Combat do
  @moduledoc """
  Facade for the combat system: the stable public API every caller (skills,
  mob AI, status effects, GM commands) goes through.

  The implementation lives in focused submodules:

  - `Combat.AutoAttack` - basic player/mob attacks, multi-hit passives,
    equipment breaks, dealt-damage procs
  - `Combat.MagicAttack` - direct nukes, magic splashes, ground skill-unit
    ticks, status DoT damage
  - `Combat.SkillAttack` - physical (BF_WEAPON) and misc/trap (BF_MISC)
    skill paths
  - `Combat.Knockback` - collision-aware knockback resolution
  - `Combat.TargetResolver` - target id to live unit state/combatant/position
  - `Combat.AttackValidator` - same-map, range, and projectile line-of-sight
    checks
  - `Combat.SplashTargets` - center+radius offensive target selection
  - `Combat.LineTargets` - straight-line offensive target selection
  - `Combat.DamageApplication` - absorption hook, session routing, heals,
    combat broadcasts
  """

  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Combat.MagicAttack
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver

  @doc """
  Executes a basic attack from player to target.

  See `Aesir.ZoneServer.Mmo.Combat.AutoAttack.execute_attack/3`.
  """
  defdelegate execute_attack(stats, player_state, target_id), to: AutoAttack
  defdelegate execute_attack(stats, player_state, target_id, recalculate), to: AutoAttack

  @doc "Executes a monster's basic attack against a unit or a player id."
  defdelegate execute_mob_attack(mob_state, target), to: AutoAttack

  @doc "Runs the monster's swing effects only when the attack passes validation."
  defdelegate execute_mob_attack(mob_state, target, on_swing), to: AutoAttack

  @doc """
  Deals a player's uncalculated zero-damage weapon hit on a monster.

  See `Aesir.ZoneServer.Mmo.Combat.AutoAttack.execute_zero_damage_hit/3`.
  """
  defdelegate execute_zero_damage_hit(player_state, target_id, attack_flag), to: AutoAttack

  @doc """
  Executes a single-target offensive skill from a caster against a target.

  Rolls a hit/flee check per hit; pass `report_hit: true` in `opts` to get
  the connected state, final prepared damage, and predicted target survival
  instead of plain `:ok`.

  See `Aesir.ZoneServer.Mmo.Combat.SkillAttack.execute_skill_attack/3`.
  """
  defdelegate execute_skill_attack(caster_state, target_id, opts), to: SkillAttack

  @doc "Executes Sonic Blow with its optional final damage and HIT acceleration."
  defdelegate execute_sonic_blow_attack(caster_state, target_id, opts), to: SkillAttack

  @doc "Executes Stave Crasher with one rolled MATK value at its mode's damage stages."
  defdelegate execute_stave_crasher_attack(caster_state, target_id, opts), to: SkillAttack

  @doc "Prepares one connected physical skill hit without delivery side effects."
  defdelegate prepare_staged_skill_attack(caster_state, target_id, opts), to: SkillAttack

  @doc "Delivers an opaque hit returned by `prepare_staged_skill_attack/3`."
  defdelegate deliver_prepared_skill_hit(prepared_hit, opts \\ []), to: SkillAttack

  @doc "Executes Acid Terror through its restricted status-DEF-ignoring damage path."
  defdelegate execute_acid_terror_attack(caster_state, target_id, opts), to: SkillAttack

  @doc """
  Executes a self/ground-centered splash skill against every offensive target
  in range.

  See `Aesir.ZoneServer.Mmo.Combat.SkillAttack.execute_splash_attack/4`.
  """
  defdelegate execute_splash_attack(caster_state, center, radius, opts), to: SkillAttack

  @doc "Executes Venom Splasher's forced-hit splash without attacker cardfix."
  defdelegate execute_forced_no_card_splash(caster_state, center, radius, opts), to: SkillAttack

  @doc """
  Executes a line skill against the primary target plus every offensive
  target standing on the straight line of cells between the caster and it.

  See `Aesir.ZoneServer.Mmo.Combat.SkillAttack.execute_line_attack/3`.
  """
  defdelegate execute_line_attack(caster_state, target_id, opts), to: SkillAttack

  @doc """
  Executes a single-target BF_MISC skill (trap) from a caster against a target.

  See `Aesir.ZoneServer.Mmo.Combat.SkillAttack.execute_misc_attack/3`.
  """
  defdelegate execute_misc_attack(caster_state, target_id, opts), to: SkillAttack

  @doc """
  Executes a center+radius BF_MISC splash (Blast Mine) against every offensive
  target in range.

  See `Aesir.ZoneServer.Mmo.Combat.SkillAttack.execute_misc_splash/4`.
  """
  defdelegate execute_misc_splash(caster_state, center, radius, opts), to: SkillAttack

  @doc """
  Executes a direct single-target magic skill from a caster against a target.

  See `Aesir.ZoneServer.Mmo.Combat.MagicAttack.execute_magic_attack/3`.
  """
  defdelegate execute_magic_attack(caster_state, target_id, opts), to: MagicAttack

  @doc """
  Applies an explicit damage amount as a single magic hit of the given element,
  bypassing MATK and MDEF.

  See `Aesir.ZoneServer.Mmo.Combat.MagicAttack.execute_magic_damage/4`.
  """
  defdelegate execute_magic_damage(caster_state, target_id, amount, opts), to: MagicAttack

  @doc """
  Executes a center+radius magic splash against every offensive target in range.

  See `Aesir.ZoneServer.Mmo.Combat.MagicAttack.execute_magic_splash/4`.
  """
  defdelegate execute_magic_splash(caster_state, center, radius, opts), to: MagicAttack

  @doc """
  Executes an eight-direction magic lane from the caster toward its target.

  See `Aesir.ZoneServer.Mmo.Combat.MagicAttack.execute_magic_line_attack/3`.
  """
  @spec execute_magic_line_attack(struct(), integer() | {atom(), integer()}, keyword()) ::
          [{atom(), integer()}] | {:error, :target_not_found | :different_map}
  defdelegate execute_magic_line_attack(caster_state, target, opts), to: MagicAttack

  @doc """
  Computes and applies a single magic skill-unit hit, broadcasting its visual.

  See `Aesir.ZoneServer.Mmo.Combat.MagicAttack.apply_skill_unit_damage/7`.
  """
  defdelegate apply_skill_unit_damage(
                caster,
                unit_type,
                target_id,
                skill_id,
                skill_level,
                element,
                skill_ratio
              ),
              to: MagicAttack

  @doc """
  Applies a magic ground-unit hit with optional multi-hit, flat-MATK, and target
  walk-delay traits.

  See `Aesir.ZoneServer.Mmo.Combat.MagicAttack.apply_skill_unit_damage/8`.
  """
  defdelegate apply_skill_unit_damage(
                caster,
                unit_type,
                target_id,
                skill_id,
                skill_level,
                element,
                skill_ratio,
                opts_or_divisions
              ),
              to: MagicAttack

  @doc "Prepares a validated ground target without calculating or delivering damage."
  @spec prepare_skill_unit_hit(struct(), {atom(), integer()}, integer()) ::
          {:ok, MagicAttack.prepared_ground_hit()} | {:error, atom()}
  defdelegate prepare_skill_unit_hit(caster, target_ref, skill_id), to: MagicAttack

  @doc "Delivers a formula-complete ground amount through the ordinary recipient hooks."
  @spec deliver_skill_unit_hit(MagicAttack.prepared_ground_hit(), non_neg_integer(), keyword()) ::
          :ok | {:ok, MagicAttack.hit_report()}
  defdelegate deliver_skill_unit_hit(prepared, amount, opts), to: MagicAttack

  @doc """
  Deals damage to a target entity (used by status effects).

  See `Aesir.ZoneServer.Mmo.Combat.MagicAttack.deal_damage/4`.
  """
  defdelegate deal_damage(target_id, damage, element \\ :neutral, source_type \\ :status_effect),
    to: MagicAttack

  @doc """
  Heals a living unit.

  See `Aesir.ZoneServer.Mmo.Combat.DamageApplication.apply_heal/4`.
  """
  defdelegate apply_heal(unit_type, unit_id, amount, source_id), to: DamageApplication

  @doc """
  Knocks a unit back away from `{from_x, from_y}`, collision-aware.

  See `Aesir.ZoneServer.Mmo.Combat.Knockback.knockback/5`.
  """
  defdelegate knockback(unit_type, unit_id, from_x, from_y, distance), to: Knockback

  @doc """
  Pulls a unit toward a requested cell through session-owned displacement.

  See `Aesir.ZoneServer.Mmo.Combat.Knockback.pull_to/4`.
  """
  defdelegate pull_to(unit_type, unit_id, target_x, target_y), to: Knockback

  @doc """
  Resolves a target's type and authoritative spatial position.

  See `Aesir.ZoneServer.Mmo.Combat.TargetResolver.resolve_target_position/1`.
  """
  defdelegate resolve_target_position(target_id), to: TargetResolver

  @doc """
  Resolves a unit id to its combatant struct.

  See `Aesir.ZoneServer.Mmo.Combat.TargetResolver.resolve_combatant/1`.
  """
  defdelegate resolve_combatant(unit_id), to: TargetResolver

  @doc "Resolves a known unit type and id to its live combatant."
  defdelegate resolve_combatant(unit_type, unit_id), to: TargetResolver

  @doc """
  Selects the valid offensive targets for a center+radius splash/footprint.

  `hits_caster` (default `false`) lets a ground unit's caster be its own
  target (Grand Cross); see `Aesir.ZoneServer.Mmo.Combat.SplashTargets.select/5`.
  """
  defdelegate splash_targets(map_name, center, radius, caster, hits_caster \\ false),
    to: SplashTargets,
    as: :select
end
