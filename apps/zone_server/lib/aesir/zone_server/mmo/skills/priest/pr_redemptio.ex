defmodule Aesir.ZoneServer.Mmo.Skills.Priest.PrRedemptio do
  @moduledoc """
  Redemptio (PR_REDEMPTIO). The Priest platinum skill that revives every nearby
  party corpse at half HP and leaves its caster at one HP. A corpse the caster's
  account group bans it from acting on is not counted, so a `:pvp`-banned caster
  fails like a cast with no corpse, spending only the listed SP. On siege
  ground, corpses are counted but not revived, so the caster still drops to
  one HP and pays the mode's penalties. On a versus map, a corpse holding
  negative versus points is counted the same way but stays dead, without an
  effect.

  Renewal: 800 SP, a 3.2 s cast plus 0.8 s fixed (DEX does not shorten it), and no
  further cost. Pre-renewal: a 4 s cast that requires at least 1% of the next
  level's base experience to begin and spends 400 SP at completion. If at least
  one corpse is counted, it drains the remaining SP and charges 0.2% of the
  next level's base experience for each corpse short of five, except on a map
  without the experience penalty.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    effect_source: :none,
    id: 1014,
    name: :pr_redemptio,
    display_name: "Redemptio",
    max_level: 1,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :magic,
    element: :holy,
    splash_radius: 14,
    cast_time: [renewal: [3_200], pre_renewal: [4_000]],
    fixed_cast_time: [renewal: [800], pre_renewal: []],
    ignore_dex: true,
    sp_cost: [renewal: [800], pre_renewal: [400]],
    quest_skill: true,
    quest_owner_job: :priest,
    damage_splash: true

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.CombatPermissions
  alias Aesir.ZoneServer.Mmo.Leveling
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AllResurrection
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @resurrection 54

  @behaviour Active

  # NOTE: Remove the catalog-only boundary when Priest quest/grant acquisition exists.
  # NOTE: Add the Hell Power gate when Aesir gains that status.
  # NOTE: Add restart-full, resurrection-EXP, and Redemptio-EXP options here when
  # Aesir gains a matching server-config surface or one of those rules becomes required.
  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:failed, PlayerState.t(), atom()}
  def cast(%{party_id: 0} = caster, :self, 1, _definition), do: {:failed, caster, :party_required}

  def cast(%{character_id: caster_id, party_id: party_id} = caster, :self, 1, definition) do
    with {:ok, party} <- PartyManager.get(party_id),
         [_corpse | _rest] = corpses <- eligible_corpses(party, caster, definition.splash_radius) do
      caster
      |> classic_penalties(length(corpses))
      |> set_hp_to_one()
      |> revive_corpses(caster_id, corpses)
    else
      [] -> {:failed, caster, :no_targets}
      {:error, _reason} -> {:failed, caster, :party_required}
    end
  end

  # A siege-ground refusal still charges the classic penalty and leaves the
  # caster at one HP: the reference refuses each counted corpse after counting it.
  defp revive_corpses(caster, caster_id, corpses) do
    if Rules.ground?(caster.map_name) do
      {:failed, caster, :invalid_target}
    else
      Enum.each(corpses, &revive(&1, caster_id))

      {:ok, caster}
    end
  end

  # Each revived corpse shows Resurrection's effect at its fixed level 3. A
  # corpse barred on a versus map was counted but stays dead.
  defp revive({target_pid, target_state}, caster_id) do
    target = {:player, target_state.character_id}

    cond do
      StatusStorage.has_status?(:player, target_state.character_id, :sc_hellpower) ->
        Effect.show_as(caster_id, target, @resurrection, 3)

      AllResurrection.versus_revive_barred?(target_state) ->
        :ok

      true ->
        with :ok <- PlayerSession.resurrect(target_pid, caster_id, 50),
             do: Effect.show_as(caster_id, target, @resurrection, 3)
    end
  end

  defp eligible_corpses(party, caster, splash_radius) do
    party
    |> PartyState.online_members()
    |> Enum.reject(&(&1.char_id == caster.character_id))
    |> Enum.flat_map(&resolve_nearby_corpse(&1.char_id, caster, splash_radius))
  end

  defp resolve_nearby_corpse(char_id, caster, splash_radius) do
    case UnitRegistry.get_unit(:player, char_id) do
      {:ok, {PlayerState, target_state, target_pid}} ->
        if nearby_corpse?(target_state, caster, splash_radius),
          do: [{target_pid, target_state}],
          else: []

      {:error, :not_found} ->
        []
    end
  end

  defp nearby_corpse?(target_state, caster, splash_radius) do
    target_state.map_name == caster.map_name and
      Unit.corpse?(target_state) and
      not Invincibility.active?(target_state) and
      not CombatPermissions.blocked?(
        {:player, caster.character_id},
        {:player, target_state.character_id}
      ) and
      Geometry.in_tile_range?(
        caster.x,
        caster.y,
        target_state.x,
        target_state.y,
        splash_radius
      )
  end

  defp set_hp_to_one(caster) do
    stats = caster.stats
    current_state = stats.current_state
    %{caster | stats: %{stats | current_state: %{current_state | hp: 1}}}
  end

  @classic_revive_limit 5
  @classic_exp_needed_percent 1

  @doc """
  Classic only: the cast begins only while the caster holds at least 1% of the
  base experience the next level needs. Renewal has no such condition.
  """
  @impl Active
  @spec begin_attempt(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, :insufficient_exp}
  def begin_attempt(%PlayerState{stats: %{progression: progression}} = caster, _target, _lv, _def) do
    if GameMode.mode() == :pre_renewal and short_of_exp?(progression),
      do: {:error, :insufficient_exp},
      else: {:ok, caster}
  end

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  defp short_of_exp?(progression) do
    next = Leveling.next_base_exp(progression)
    next > 0 and progression.base_exp * 100 < next * @classic_exp_needed_percent
  end

  @doc "A completed cast spends the listed SP even when no corpse is counted."
  @impl Active
  @spec dynamic_cost(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) :: Cost.t()
  def dynamic_cost(_caster, _target, _level, definition), do: %Cost{sp: hd(definition.sp_cost)}

  defp classic_penalties(caster, counted) do
    if GameMode.mode() == :pre_renewal do
      caster = classic_exp_penalty(caster, counted)
      put_in(caster.stats.current_state.sp, 0)
    else
      caster
    end
  end

  # Classic charges base experience for every corpse short of five: 1% of the next
  # level split five ways, so 0.2% per missing corpse. A map without the
  # experience penalty charges none.
  defp classic_exp_penalty(caster, counted) when counted >= @classic_revive_limit, do: caster

  defp classic_exp_penalty(%{stats: %{progression: progression}} = caster, counted) do
    if MapFlags.get(caster.map_name, :noexppenalty) do
      caster
    else
      missing = @classic_revive_limit - counted
      loss = min(progression.base_exp, div(Leveling.next_base_exp(progression) * missing, 500))
      put_in(caster.stats.progression.base_exp, progression.base_exp - loss)
    end
  end
end
