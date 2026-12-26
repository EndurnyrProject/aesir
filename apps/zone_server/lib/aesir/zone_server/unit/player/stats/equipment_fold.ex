defmodule Aesir.ZoneServer.Unit.Player.Stats.EquipmentFold do
  @moduledoc """
  The deterministic equipment fold of the player stat pipeline.

  Reduces the worn inventory rows into the equipment layer of a `Stats` struct:
  the flat item-DB and refine bonuses, each host and in-range card `on_equip`
  program, each worn item's random option programs, the autobonus proc
  registrations, the side effects those programs queue (they run on every
  full calculation), the item and card unequip scripts retained for when the
  row comes off, and the resolved weapon hands. Each program runs with the `:lr_flag` of its slot: the
  ammunition's `:arrow` (it arms no autocast), a left-hand weapon's and every
  card in the left hand's `:weapon`, a shield's own script `:shield`, so
  `BonusKeys.slot_destination/2` routes its bonuses. Autocasts register into the per-trigger lists of
  `EquipAutocast.register/3` in the order the worn scripts run, each carrying
  the id of the card that armed it; on-hit status bonuses register into
  `EquipAddEff`'s ordered lists the same way.
  Pure: it reads the item and refine catalogs and writes only to
  the struct it is given. Equipment queries read one slot snapshot rebuilt from
  all worn rows before any item, card, option, or active autobonus is evaluated.
  """

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.Combat.EquipAddEff
  alias Aesir.ZoneServer.Mmo.Combat.EquipAutocast
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipLocation
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipScript
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemCraft
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.ItemManagement.Items
  alias Aesir.ZoneServer.Mmo.ItemManagement.NoEquip
  alias Aesir.ZoneServer.Mmo.ItemManagement.RandomOptions
  alias Aesir.ZoneServer.Mmo.ItemManagement.RandomOptions.Option
  alias Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.BonusKeys
  alias Aesir.ZoneServer.Mmo.Refine.RefineDatabase
  alias Aesir.ZoneServer.Script.Rathena
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Modifiers
  alias Aesir.ZoneServer.Unit.Player.WeaponHand

  @typedoc "Inputs merged into every equipment program's `EquipScript.inputs/0`."
  @type extra_inputs :: %{
          optional(:character_info) => Rathena.character_info() | nil,
          optional(:map_name) => String.t() | nil,
          optional(:temporary_card_id) => pos_integer() | nil,
          optional(:local_time) => NaiveDateTime.t()
        }

  @max_autobonuses 50

  @doc """
  Applies equipment modifiers to stats from the equipped inventory items.

  When `equipped_items` is a list or index-keyed map of `InventoryItem`s, this
  rebuilds the worn `Equipment` struct (so weapon-type/shield-dependent
  calculations such as ASPD see the correct gear), caches item instance metadata
  in `worn_items`,
  and folds each host's flat `item_db` bonuses followed by the host and valid
  in-range card `on_equip` programs into modifiers, proc registrations, queued
  side effects, and retained unequip effects. A program whose item the
  `:map_name` input's map restricts (`NoEquip`) runs nothing. Surviving active proc
  generations re-evaluate their primary programs through
  the same equipment merge rules. `extra_inputs` is merged into every program's
  inputs: `:character_info` (the wearer's `PlayerState`, read by `strcharinfo`)
  and `:local_time` (read by `gettime`; captured once per fold when absent).
  When `equipped_items` is `nil`, the fold reruns
  from the cached `worn_items` instead - equipment cannot have changed, but the
  program level inputs (`BaseLevel`/`JobLevel`) follow the current progression,
  so a level-up recompute refreshes level-gated bonuses without threading the
  inventory through every call site. An empty cache has nothing to refold, so
  that case preserves legacy modifier state while clearing derived equipment
  proc and unequip runtime maps. Supplying `:temporary_card_id`, including
  `nil`, instead requests an authoritative fold even with no worn items, so
  ending the temporary source clears its old contribution. Its catalog program
  runs after worn scripts with zero refine and neutral hand context, without
  host bonuses, worn-item restrictions, proc hosts or unequip cleanup.
  """
  @spec apply_equipment_modifiers(
          Stats.t(),
          [InventoryItem.t()] | %{optional(any()) => InventoryItem.t()} | nil,
          extra_inputs()
        ) :: Stats.t()
  def apply_equipment_modifiers(stats, equipped_items \\ nil, extra_inputs \\ %{})

  def apply_equipment_modifiers(%Stats{worn_items: [], pet_bonus: nil} = stats, nil, extra_inputs)
      when not is_map_key(extra_inputs, :temporary_card_id) do
    %{
      stats
      | equip_autobonuses: %{},
        active_autobonuses: %{},
        unequip_effects: %{}
    }
  end

  def apply_equipment_modifiers(%Stats{} = stats, nil, extra_inputs) do
    stats
    |> fold_equipment(stats.worn_items, extra_inputs)
    |> put_weapon_hands(stats.worn_items)
  end

  def apply_equipment_modifiers(%Stats{} = stats, equipped_items, extra_inputs)
      when is_list(equipped_items) or is_map(equipped_items) do
    worn = wear(stats, equipped_items, Map.get(extra_inputs, :map_name))

    worn
    |> fold_equipment(worn.worn_items, extra_inputs)
    |> put_weapon_hands(worn.worn_items)
  end

  @doc """
  Records `equipped_items` as the worn equipment, without folding their
  bonuses: the next calculation without explicit items folds them. `map_name`
  is the map a newly worn item is put on.
  """
  @spec wear(
          Stats.t(),
          [InventoryItem.t()] | %{optional(any()) => InventoryItem.t()},
          String.t() | nil
        ) :: Stats.t()
  def wear(%Stats{} = stats, equipped_items, map_name) do
    worn_items =
      equipped_items
      |> Stats.normalize_items()
      |> Enum.map(
        &%{
          id: &1.id,
          nameid: &1.nameid,
          refine: &1.refine,
          equip: &1.equip,
          card0: &1.card0,
          card1: &1.card1,
          card2: &1.card2,
          card3: &1.card3,
          craft: &1.craft,
          random_options: &1.random_options,
          equipped_on: equipped_on(stats.worn_items, &1, map_name)
        }
      )

    %{stats | equipment: Stats.equipment_from_inventory(equipped_items), worn_items: worn_items}
  end

  # The map an item was put on: a row already worn keeps the map it was put on
  # with, a newly worn one (or every row at login) takes the current map. A
  # worn row whose refine changed was refined, which takes the item off and
  # puts it back on, so it takes the current map too.
  defp equipped_on(worn_items, %{id: id, refine: refine}, map_name) when is_integer(id) do
    case Enum.find(worn_items, &(&1.id == id)) do
      %{refine: ^refine, equipped_on: equipped_on} -> equipped_on
      _ -> map_name
    end
  end

  defp equipped_on(_worn_items, _row, map_name), do: map_name

  defp fold_equipment(stats, worn_items, extra_inputs) do
    fold = equipment_fold_result(stats, worn_items, extra_inputs)
    {equipment_bonuses, granted_skills} = split_granted_skills(fold.bonuses)

    %{
      stats
      | equip_autobonuses: fold.registrations,
        active_autobonuses: fold.active,
        script_effects: stats.script_effects ++ fold.restores ++ fold.effects,
        unequip_effects: fold.cleanups,
        granted_skills: granted_skills,
        modifiers: %{stats.modifiers | equipment: equipment_bonuses}
    }
  end

  # The scripts run in the order `status_calc_pc` runs them: the active
  # autobonus programs, then each worn item's own script by equipment slot (the
  # ammunition's after every other item), then every worn item's cards by
  # equipment slot and card slot, then every worn item's random options by
  # equipment slot and option slot (the ammunition's never run). Their bonuses merge in that order, and a
  # script's `skill_lv` reads see the learned levels joined with what the
  # scripts before it granted. An active autobonus that grants a skill makes
  # the worn scripts run again with that grant visible. Every run of the active
  # programs also performs their side effects again (a `heal` heals on each
  # full recalculation while the autobonus lasts), so the final pass's effects
  # are queued in `script_effects`, followed by the worn scripts' own (a
  # status a script starts is started again on each full recalculation).
  defp equipment_fold_result(stats, worn_items, extra_inputs) do
    inputs = fold_inputs(stats, worn_items, extra_inputs)

    {_fold, _active, active_results} =
      first_pass = fold_with_actives(stats, worn_items, inputs, inputs)

    active_grants = granted_by(active_results)

    {fold, active, active_results} =
      if active_grants == %{},
        do: first_pass,
        else: fold_with_actives(stats, worn_items, inputs, see_grants(inputs, active_grants))

    auto_casts = active_auto_casts(active_results, worn_items) ++ fold.auto_casts
    add_effs = active_add_effs(active_results, worn_items) ++ fold.add_effs

    bonuses =
      active_results
      |> Enum.map(fn {_registration, result} -> result.modifiers end)
      |> Enum.concat(Enum.reverse(fold.modifier_steps))
      |> Enum.reduce(fold.bonuses, &merge_equip_modifiers(&2, &1))
      |> register_auto_casts(auto_casts)
      |> register_add_effs(add_effs)
      |> finalize_equipment_bonuses()

    restores = Enum.flat_map(active_results, fn {_registration, result} -> result.effects end)

    fold
    |> Map.put(:bonuses, bonuses)
    |> Map.put(:active, active)
    |> Map.put(:restores, restores)
  end

  defp fold_inputs(stats, worn_items, extra_inputs) do
    stats.progression
    |> equip_script_inputs(equip_stat_params(stats), 0)
    |> Map.put(:current_hp, current_hp(stats))
    |> Map.put(:equipped_item_counts, equipped_item_counts(worn_items))
    |> Map.put(:equipped_slots, equipped_slots(worn_items))
    |> Map.merge(extra_inputs)
    |> Map.put_new_lazy(:local_time, &NaiveDateTime.local_now/0)
  end

  @doc """
  The worn rows whose item has a put-on script, keyed by row id with their
  refine level, in worn order. Read from the recorded worn items, so a row put
  on while a pending landing holds the calculation counts.
  """
  @spec put_on_items(Stats.t()) :: [{pos_integer(), non_neg_integer()}]
  def put_on_items(%Stats{worn_items: worn_items}) do
    for item <- worn_items, put_on_program(item) != nil, do: {script_row_id!(item), item.refine}
  end

  @doc """
  Evaluates the put-on script of the worn row `row_id` with the inputs its own
  script runs with. An item the map it was put on restricts (`NoEquip`) runs
  nothing.
  """
  @spec put_on_effects(Stats.t(), pos_integer(), extra_inputs()) :: [EquipScript.effect()]
  def put_on_effects(%Stats{worn_items: worn_items} = stats, row_id, extra_inputs) do
    with %{} = item <- Enum.find(worn_items, &(&1.id == row_id)),
         [_ | _] = program <- put_on_program(item),
         false <- NoEquip.restricted?(item.nameid, item.equipped_on) do
      {:ok, item_def} = ItemManagement.get_item_by_id(item.nameid)

      inputs =
        stats
        |> fold_inputs(worn_items, extra_inputs)
        |> Map.put(:refine, item.refine)
        |> put_lr_flag(lr_flag(item, item_def, nil))

      EquipScript.evaluate(program, inputs).effects
    else
      _ -> []
    end
  end

  @doc """
  The effects of a row's or card's unequip script as it comes off. A script
  that reads the wearer's current state (`EquipScript.reads_current_state?/1`)
  is evaluated here with the stats after the row came off; any other keeps the
  effects its last calculation evaluated.
  """
  @spec unequip_effects(Stats.t(), Stats.unequip_cleanup(), extra_inputs()) ::
          [EquipScript.effect()]
  def unequip_effects(%Stats{} = stats, %{program: program, refine: refine}, extra_inputs) do
    inputs = stats |> fold_inputs(stats.worn_items, extra_inputs) |> Map.put(:refine, refine)
    EquipScript.evaluate(program, inputs).effects
  end

  def unequip_effects(_stats, %{effects: effects}, _extra_inputs), do: effects

  defp put_on_program(item) do
    case ItemManagement.get_item_by_id(item.nameid) do
      {:ok, %ItemDefinition{on_put_on: program}} -> program
      _missing -> nil
    end
  end

  defp fold_with_actives(stats, worn_items, active_inputs, worn_inputs) do
    fold =
      worn_items
      |> fold_worn_items(worn_inputs)
      |> fold_temporary_card(worn_inputs)
      |> fold_pet_bonus(stats, worn_inputs)

    active =
      retain_active_autobonuses(
        stats.active_autobonuses,
        stats.equip_autobonuses,
        fold.registrations
      )

    {fold, active,
     evaluate_actives(active, fold.registrations, worn_items, active_inputs, stats.pet_bonus)}
  end

  defp fold_temporary_card(fold, %{temporary_card_id: id} = inputs)
       when is_integer(id) and id > 0 do
    case Items.by_id(id) do
      {:ok, %{on_equip: program}} when is_list(program) ->
        inputs =
          inputs
          |> Map.put(:refine, 0)
          |> Map.put(:learned_skills, fold.visible)
          |> Map.drop([:lr_flag, :random_option])

        result = EquipScript.evaluate(program, inputs)

        %{
          fold
          | modifier_steps: [mark_card_stats(result.modifiers) | fold.modifier_steps],
            visible: with_grants(fold.visible, granted_by([{:temporary_card, result}]))
        }

      _missing_program ->
        fold
    end
  end

  defp fold_temporary_card(fold, _inputs), do: fold

  # The pet's program runs after every other script, with no refine or hand
  # context and the pet's live state as its `:pet` input, and is collected
  # like an item's own script. Its autocasts carry no card and register after
  # every worn source's. Its autobonus registrations outlive the recompute that
  # made them: they stay until the pet object goes away (`pet_bonus` becomes
  # `nil`), whether or not a later run still reaches their statement.
  defp fold_pet_bonus(fold, %Stats{pet_bonus: nil}, _inputs), do: fold

  defp fold_pet_bonus(
         fold,
         %Stats{pet_bonus: %{program: program, inputs: pet_inputs}} = stats,
         inputs
       ) do
    inputs =
      inputs
      |> Map.put(:refine, 0)
      |> Map.put(:learned_skills, fold.visible)
      |> Map.drop([:lr_flag, :random_option])
      |> Map.merge(pet_inputs)

    result = EquipScript.evaluate(program, inputs)
    order = {5, {0, 0}}
    add_effs = if result.add_effs == [], do: [], else: [{order, result.add_effs}]

    %{
      fold
      | modifier_steps: [mark_card_stats(result.modifiers) | fold.modifier_steps],
        visible: with_grants(fold.visible, granted_by([{:pet, result}])),
        auto_casts: fold.auto_casts ++ Enum.map(result.auto_casts, &{order, &1, 0}),
        add_effs: fold.add_effs ++ add_effs,
        effects: fold.effects ++ result.effects,
        registrations:
          fold.registrations
          |> Map.merge(carried_pet_autobonuses(stats.equip_autobonuses, inputs))
          |> register_pet_autobonuses(result.pet_autobonuses, pet_inputs, inputs)
    }
  end

  defp carried_pet_autobonuses(previous, inputs) do
    for {{:pet, _ordinal} = key, registration} <- previous, into: %{} do
      {key, %{registration | secondary_effects: effects(registration.secondary, inputs)}}
    end
  end

  # A pet registration is refused when its trigger list (attack, when hit, on
  # skill) already holds one with the same bonus script, or holds the maximum.
  defp register_pet_autobonuses(registrations, autobonuses, pet_inputs, inputs) do
    Enum.reduce(autobonuses, registrations, fn autobonus, acc ->
      pets = for {{:pet, _ordinal}, registration} <- acc, do: registration
      list = autobonus_list(autobonus.trigger)
      same_list = Enum.filter(pets, &(autobonus_list(&1.trigger) == list))

      if length(same_list) >= @max_autobonuses or
           Enum.any?(same_list, &(&1.primary == autobonus.bonus)) do
        acc
      else
        ordinal = length(pets)
        secondary = autobonus.other || []

        Map.put(acc, {:pet, ordinal}, %{
          source_identity: {:pet, pet_inputs.pet.class},
          refine: 0,
          source_order: {0, ordinal},
          trigger: autobonus.trigger,
          rate: autobonus.rate,
          duration_ms: autobonus.duration_ms,
          battle_flag: autobonus.battle_flag,
          primary: autobonus.bonus,
          secondary: secondary,
          secondary_effects: effects(secondary, inputs)
        })
      end
    end)
  end

  defp effects(program, inputs), do: EquipScript.evaluate(program, inputs).effects

  # The active programs run before any worn script, so they see the learned
  # levels and the grants of the active programs before them only.
  defp evaluate_actives(active, registrations, worn_items, inputs, pet_bonus) do
    active
    |> Enum.map(fn {key, _generation} -> Map.fetch!(registrations, key) end)
    |> Enum.sort_by(&active_order(&1, worn_items))
    |> Enum.map_reduce(inputs, fn registration, inputs ->
      result =
        EquipScript.evaluate(registration.primary, active_inputs(registration, inputs, pet_bonus))

      {{registration, result}, see_grants(inputs, granted_by([{registration, result}]))}
    end)
    |> elem(0)
  end

  defp active_inputs(%{source_identity: {:pet, _class}}, inputs, %{inputs: pet_inputs}),
    do: Map.merge(%{inputs | refine: 0}, pet_inputs)

  defp active_inputs(registration, inputs, _pet_bonus),
    do: %{inputs | refine: registration.refine}

  defp granted_by(results) do
    Enum.reduce(results, %{}, fn {_source, result}, acc ->
      Enum.reduce(result.modifiers, acc, fn
        {{:granted_skill, skill_id}, level}, acc ->
          Map.update(acc, skill_id, level, &max(&1, level))

        _modifier, acc ->
          acc
      end)
    end)
  end

  defp see_grants(inputs, grants),
    do: Map.update!(inputs, :learned_skills, &with_grants(&1, grants))

  defp with_grants(skills, grants),
    do: Map.merge(skills, grants, fn _skill_id, held, granted -> max(held, granted) end)

  # Autocasts register in the order the worn scripts run: the active autobonus
  # programs first (attack, then when-hit, then on-skill autobonuses), then each
  # worn item's own script by equipment slot, then every worn item's cards by
  # equipment slot and card slot, then every worn item's random options by
  # equipment slot and option slot. That order decides which entry a duplicate
  # merges into and which proc resolves first.
  defp register_auto_casts(bonuses, auto_casts) do
    auto_casts
    |> Enum.sort_by(fn {order, _registration, _card_id} -> order end)
    |> Enum.reduce(bonuses, fn {_order, registration, card_id}, acc ->
      EquipAutocast.register(acc, registration, card_id)
    end)
  end

  # On-hit status bonuses register in the order `status_calc_pc` runs the
  # scripts: the active autobonus programs, each worn item's own script by
  # equipment slot, the ammunition's after every other item, then every worn
  # item's cards by equipment slot and card slot, then its random options.
  defp register_add_effs(bonuses, add_effs) do
    registered =
      add_effs
      |> Enum.sort_by(fn {order, _bonuses} -> order end)
      |> Enum.flat_map(fn {_order, bonuses} -> bonuses end)

    EquipAddEff.register(bonuses, registered)
  end

  defp active_add_effs(active_results, worn_items) do
    Enum.flat_map(active_results, fn
      {_registration, %{add_effs: []}} -> []
      {registration, result} -> [{active_order(registration, worn_items), result.add_effs}]
    end)
  end

  defp source_add_effs([], _item, _card_slot), do: []

  defp source_add_effs(add_effs, item, nil) do
    phase = if :ammo in EquipLocation.bitmask_to_location_atoms(item.equip), do: 2, else: 1
    [{{phase, {equip_index!(item), -1}}, add_effs}]
  end

  defp source_add_effs(add_effs, item, card_slot),
    do: [{{3, {equip_index!(item), card_slot}}, add_effs}]

  # The pet's active programs run after the player's own.
  defp active_order(%{source_identity: {:pet, _class}} = registration, _worn_items) do
    {_phase, ordinal} = registration.source_order
    {0, {3 + autobonus_list(registration.trigger), 0, 0, ordinal}}
  end

  defp active_order(registration, worn_items) do
    {worn_ordinal, lexical_slot} = registration.source_order
    list = autobonus_list(registration.trigger)
    phase = source_phase(registration.source_identity)
    slot = equip_index!(Enum.at(worn_items, worn_ordinal))
    {0, {list, phase, slot, lexical_slot}}
  end

  defp active_auto_casts(active_results, worn_items) do
    Enum.flat_map(active_results, fn
      {_registration, %{auto_casts: []}} -> []
      {registration, result} -> active_auto_casts(registration, result, worn_items)
    end)
  end

  defp active_auto_casts(registration, result, worn_items) do
    order = active_order(registration, worn_items)
    Enum.map(result.auto_casts, &{order, &1, 0})
  end

  defp autobonus_list(:attack), do: 0
  defp autobonus_list(:when_hit), do: 1
  defp autobonus_list({:on_skill, _skill_id}), do: 2

  defp source_phase({:host, _item_id}), do: 1
  defp source_phase({:card, _slot, _item_id}), do: 3
  defp source_phase({:option, _index, _option_id}), do: 4

  defp source_auto_casts([], _item, _card_slot, _source_id), do: []

  defp source_auto_casts(auto_casts, item, nil, _source_id) do
    order = {1, {equip_index!(item), -1}}
    Enum.map(auto_casts, &{order, &1, 0})
  end

  defp source_auto_casts(auto_casts, item, card_slot, card_id) do
    order = {3, {equip_index!(item), card_slot}}
    Enum.map(auto_casts, &{order, &1, card_id})
  end

  defp equip_index!(item) do
    case EquipLocation.equip_index(item.equip) do
      nil ->
        raise ArgumentError,
              "worn item #{inspect(item.nameid)} at position #{inspect(item.equip)} " <>
                "occupies no equipment slot"

      index ->
        index
    end
  end

  defp put_weapon_hands(stats, worn_items) do
    equipment = stats.modifiers.equipment

    %{
      stats
      | right_hand: weapon_hand(worn_items, :right_hand, Map.get(equipment, :weapon_atk, 0)),
        left_hand: weapon_hand(worn_items, :left_hand, Map.get(equipment, :left_weapon_atk, 0))
    }
  end

  defp weapon_hand(worn_items, slot, bonus) do
    case Enum.find(worn_items, &worn_in_slot?(&1, slot)) do
      nil -> nil
      item -> weapon_hand(item, slot, bonus, ItemManagement.get_item_by_id(item.nameid))
    end
  end

  defp weapon_hand(item, slot, bonus, {:ok, %ItemDefinition{type: :weapon} = item_def}) do
    {refine_atk, overrefine_band} = weapon_refine(item_def, item.refine)
    base_atk = WeaponHand.weapon_atk(item_def.attack, bonus)

    %WeaponHand{
      item_id: item.nameid,
      subtype: item_def.subtype,
      element: weapon_element(item_def, item),
      base_atk: base_atk,
      bonus_atk: base_atk - item_def.attack,
      weapon_level: item_def.weapon_level,
      refine_atk: refine_atk,
      overrefine_band: overrefine_band,
      slot: slot
    }
  end

  defp weapon_hand(_item, _slot, _bonus, _item_result), do: nil

  defp worn_in_slot?(item, slot) do
    locations = EquipLocation.bitmask_to_location_atoms(item.equip)
    slot in locations and (slot == :right_hand or :right_hand not in locations)
  end

  defp weapon_element(%ItemDefinition{attack_element: element}, _item)
       when is_atom(element) and not is_nil(element),
       do: element

  defp weapon_element(_item_def, item) do
    case ItemCraft.from_map(item.craft) do
      {:ok, %ItemCraft{kind: :forged, element: element}} -> element
      _ -> :neutral
    end
  end

  defp weapon_refine(_item_def, refine) when refine <= 0, do: {0, 0}

  defp weapon_refine(%ItemDefinition{weapon_level: level}, refine) do
    case RefineDatabase.level_info(:weapon, level, refine) do
      %{bonus: bonus, randombonus_max: random} -> {div(bonus, 100), div(random, 100)}
      nil -> {0, 0}
    end
  end

  @doc """
  Equipment DEF after the `def_rate` percentage modifier (a negative rate can
  only reduce it to zero).
  """
  @spec scaled_equipment_def(map()) :: integer()
  def scaled_equipment_def(equipment_modifiers) do
    raw_def = Map.get(equipment_modifiers, :def, 0)
    rate = max(0, 100 + Map.get(equipment_modifiers, :def_rate, 0))
    div(raw_def * rate, 100)
  end

  # Sums flat item bonuses across the equipped items. Weapon MATK becomes a
  # variance band while non-weapon MATK stays flat. Refine bonuses, overrefine,
  # and trait riders accumulate in the same pass; armor refine DEF rounds once
  # after the reduction. `aspd_rate` defaults to 100 (no modifier).
  # The wearer's base stats (allocated points plus job bonuses) that an
  # `on_equip` `readparam(bStr)` reads. Deliberately excludes equipment, status
  # and passive contributions: equip scripts run before those in the recompute
  # pipeline, and reading them would make an equipment bonus depend on the very
  # bonuses being computed.
  @stat_param_keys [:str, :agi, :vit, :int, :dex, :luk, :pow, :sta, :wis, :spl, :con, :crt]

  @spec equip_stat_params(Stats.t()) :: %{atom() => integer()}
  defp equip_stat_params(%Stats{base_stats: base, modifiers: %Modifiers{job_bonuses: job}})
       when not is_nil(base) do
    Map.new(@stat_param_keys, fn stat ->
      {stat, Map.get(base, stat, 0) + Map.get(job, stat, 0)}
    end)
  end

  defp equip_stat_params(%Stats{}), do: %{}

  defp current_hp(%Stats{current_state: %{hp: hp}}), do: hp
  defp current_hp(%Stats{}), do: 0

  defp equipped_slots(worn_items) do
    slots = EquipLocation.equip_index_order() |> Enum.with_index() |> Map.new()

    entries =
      for item <- worn_items,
          {:ok, %ItemDefinition{} = definition} <- [ItemManagement.get_item_by_id(item.nameid)],
          location <- EquipLocation.bitmask_to_location_atoms(item.equip) do
        snapshot = %{
          id: item.nameid,
          refine: item.refine,
          view: ItemDefinition.script_view(definition)
        }

        {Map.fetch!(slots, location), snapshot}
      end

    Enum.reduce(entries, %{}, fn {index, snapshot}, acc -> Map.put_new(acc, index, snapshot) end)
  end

  defp equipped_item_counts(worn_items) do
    Enum.reduce(worn_items, %{}, fn item, counts ->
      counts = increment_equipped_count(counts, item.nameid)

      case ItemManagement.get_item_by_id(item.nameid) do
        {:ok, %ItemDefinition{} = item_def} ->
          item
          |> in_range_card_ids(item_def)
          |> Enum.reduce(counts, &increment_valid_card_count/2)

        _ ->
          counts
      end
    end)
  end

  defp increment_equipped_count(counts, item_id) when is_integer(item_id) and item_id > 0,
    do: Map.update(counts, item_id, 1, &(&1 + 1))

  defp increment_equipped_count(counts, _item_id), do: counts

  defp increment_valid_card_count(card_id, counts) when is_integer(card_id) and card_id > 0 do
    case ItemManagement.get_item_by_id(card_id) do
      {:ok, %ItemDefinition{type: :card}} -> increment_equipped_count(counts, card_id)
      _ -> counts
    end
  end

  defp increment_valid_card_count(_card_id, counts), do: counts

  defp retain_active_autobonuses(active, previous_registrations, current_registrations) do
    Map.filter(active, fn {key, _generation} ->
      with {:ok, %{source_identity: identity}} when not is_nil(identity) <-
             Map.fetch(previous_registrations, key),
           {:ok, %{source_identity: ^identity}} <- Map.fetch(current_registrations, key) do
        true
      else
        _ -> false
      end
    end)
  end

  defp fold_worn_items(worn_items, inputs) do
    worn_items
    |> Enum.with_index()
    |> Enum.flat_map(fn {item, worn_ordinal} -> item_sources(item, worn_ordinal) end)
    |> Enum.sort_by(& &1.order)
    |> Enum.reduce(
      %{
        bonuses: empty_equipment_bonuses(),
        modifier_steps: [],
        visible: inputs.learned_skills,
        auto_casts: [],
        add_effs: [],
        registrations: %{},
        effects: [],
        cleanups: %{}
      },
      &apply_source(restrict(&1, Map.get(inputs, :map_name)), inputs, &2)
    )
  end

  # On a map that restricts it, an item's own script, a card's script (by the
  # card's restriction) and the item's random option scripts add no bonus, arm
  # no proc and queue no effect; the item's flat bonuses and its unequip
  # scripts still apply.
  defp restrict(%{option: _option} = source, map_name) do
    if NoEquip.restricted?(restricting_item(source), map_name),
      do: %{source | program: []},
      else: source
  end

  defp restrict(source, map_name),
    do: Map.put(source, :restricted?, NoEquip.restricted?(restricting_item(source), map_name))

  defp gate(result, %{restricted?: true}),
    do: %{result | modifiers: %{}, auto_casts: [], add_effs: [], autobonuses: [], effects: []}

  defp gate(result, _source), do: result

  defp restricting_item(%{option: _option, item: item}), do: item.nameid
  defp restricting_item(%{card_slot: nil, host_def: host_def}), do: host_def.id
  defp restricting_item(%{source_def: card_def}), do: card_def.id

  defp apply_source(%{option: _option} = source, inputs, fold),
    do: apply_option_source(source, inputs, fold)

  defp apply_source(source, inputs, fold), do: apply_equipment_source(source, inputs, fold)

  # A worn item's script sources: its own script, then its in-range cards. The
  # autobonus statements are numbered per worn item across them in that order,
  # which keys their registrations whatever order the scripts run in.
  defp item_sources(item, worn_ordinal) do
    case ItemManagement.get_item_by_id(item.nameid) do
      {:ok, %ItemDefinition{} = item_def} ->
        slot = EquipLocation.equip_index(item.equip)

        host_phase =
          if :ammo in EquipLocation.bitmask_to_location_atoms(item.equip), do: 2, else: 1

        {sources, next_slot} =
          [{item_def, nil} | card_sources(item, item_def)]
          |> Enum.map_reduce(0, fn {source_def, card_slot}, next_slot ->
            {program, next_slot} = number_autobonuses(source_def.on_equip || [], next_slot)

            source = %{
              order: source_order(host_phase, slot, card_slot),
              source_def: source_def,
              host_def: item_def,
              card_slot: card_slot,
              item: item,
              worn_ordinal: worn_ordinal,
              program: program
            }

            {source, next_slot}
          end)

        sources ++ option_sources(item, host_phase, slot, worn_ordinal, next_slot)

      _ ->
        []
    end
  end

  # The worn item's random options, after every card, in option-slot order:
  # an empty slot, an unknown option or one without a program runs nothing, and
  # the ammunition's options never run. Their autobonus statements continue the
  # item's numbering.
  defp option_sources(_item, 2, _slot, _worn_ordinal, _next_slot), do: []

  defp option_sources(item, _host_phase, slot, worn_ordinal, next_slot) do
    item.random_options
    |> Enum.with_index()
    |> Enum.flat_map(fn {option, index} -> option_program(option, index) end)
    |> Enum.map_reduce(next_slot, fn {option, index, program}, next_slot ->
      {program, next_slot} = number_autobonuses(program, next_slot)

      source = %{
        order: {4, {slot, index}},
        option: {index, option},
        item: item,
        worn_ordinal: worn_ordinal,
        program: program
      }

      {source, next_slot}
    end)
    |> elem(0)
  end

  defp option_program(%{id: 0}, _index), do: []

  defp option_program(%{id: id} = option, index) do
    case RandomOptions.option(id) do
      {:ok, %Option{program: program}} when is_list(program) -> [{option, index, program}]
      _ -> []
    end
  end

  # An option script runs with the item's refine, sees the skills granted so
  # far, reads its own id, value and param, and runs as `:weapon` in an item
  # worn only in the left hand. Its autocasts carry no card.
  defp apply_option_source(%{item: item, option: {index, option}} = source, inputs, fold) do
    locations = EquipLocation.bitmask_to_location_atoms(item.equip)
    left_only? = :left_hand in locations and :right_hand not in locations

    source_inputs =
      inputs
      |> Map.put(:refine, item.refine)
      |> Map.put(:learned_skills, fold.visible)
      |> Map.put(:random_option, option)
      |> put_lr_flag(if(left_only?, do: :weapon))

    result = EquipScript.evaluate(source.program, source_inputs)

    registrations =
      install_autobonuses(
        result.autobonuses,
        fold.registrations,
        {:option, index, option.id},
        item.nameid,
        item,
        source_inputs,
        source.worn_ordinal
      )

    add_effs = if result.add_effs == [], do: [], else: [{source.order, result.add_effs}]

    %{
      fold
      | modifier_steps: [mark_card_stats(result.modifiers) | fold.modifier_steps],
        visible: with_grants(fold.visible, granted_by([{source, result}])),
        auto_casts: fold.auto_casts ++ Enum.map(result.auto_casts, &{source.order, &1, 0}),
        add_effs: fold.add_effs ++ add_effs,
        registrations: registrations,
        effects: fold.effects ++ result.effects
    }
  end

  defp source_order(host_phase, slot, nil), do: {host_phase, {slot, -1}}
  defp source_order(_host_phase, slot, card_slot), do: {3, {slot, card_slot}}

  defp put_lr_flag(inputs, nil), do: inputs
  defp put_lr_flag(inputs, lr_flag), do: Map.put(inputs, :lr_flag, lr_flag)

  # The ammunition runs as `:arrow`. An item worn only in the left hand runs its
  # own script as `:weapon` when it is a weapon and `:shield` otherwise, and every
  # card in it as `:weapon`. A two-handed weapon is a right-hand item.
  defp lr_flag(item, item_def, card_slot) do
    locations = EquipLocation.bitmask_to_location_atoms(item.equip)

    cond do
      :ammo in locations -> :arrow
      :left_hand not in locations or :right_hand in locations -> nil
      card_slot != nil or item_def.type == :weapon -> :weapon
      true -> :shield
    end
  end

  defp apply_equipment_source(%{item: item, card_slot: card_slot} = source, inputs, fold) do
    source_def = source.source_def

    source_inputs =
      inputs
      |> Map.put(:refine, item.refine)
      |> Map.put(:learned_skills, fold.visible)
      |> put_lr_flag(lr_flag(item, source.host_def, card_slot))

    result = source.program |> EquipScript.evaluate(source_inputs) |> gate(source)

    registrations =
      install_autobonuses(
        result.autobonuses,
        fold.registrations,
        autobonus_source_identity(source_def.id, card_slot),
        source_def.id,
        item,
        source_inputs,
        source.worn_ordinal
      )

    cleanups =
      install_unequip_cleanup(
        fold.cleanups,
        source_def,
        card_slot,
        item,
        source_inputs,
        source.worn_ordinal
      )

    auto_casts = source_auto_casts(result.auto_casts, item, card_slot, source_def.id)
    modifiers = if card_slot, do: mark_card_stats(result.modifiers), else: result.modifiers

    %{
      fold
      | bonuses: accumulate_host_bonus(fold.bonuses, source),
        modifier_steps: [modifiers | fold.modifier_steps],
        visible: with_grants(fold.visible, granted_by([{source, result}])),
        auto_casts: fold.auto_casts ++ auto_casts,
        add_effs: fold.add_effs ++ source_add_effs(result.add_effs, item, card_slot),
        registrations: registrations,
        effects: fold.effects ++ result.effects,
        cleanups: cleanups
    }
  end

  defp accumulate_host_bonus(bonuses, %{card_slot: nil, host_def: item_def, item: item}) do
    bonuses
    |> accumulate_item_bonus(item_def, item.refine)
    |> accumulate_weapon_range(item_def, item.equip)
  end

  defp accumulate_host_bonus(bonuses, _card_source), do: bonuses

  defp accumulate_weapon_range(bonuses, %ItemDefinition{type: :weapon, range: range}, equip) do
    locations = EquipLocation.bitmask_to_location_atoms(equip)
    key = if :right_hand in locations, do: :rh_range, else: :lh_range
    Map.update!(bonuses, key, &(&1 + range))
  end

  defp accumulate_weapon_range(bonuses, _item, _equip), do: bonuses

  # A worn item's and each card's unequip script, evaluated with the inputs of
  # this fold unless it reads the wearer's current state (`unequip_effects/3`
  # evaluates it then), and run when the row comes off (the item's first, then its
  # cards' by slot) or is refined, which takes it off and puts it back on.
  defp install_unequip_cleanup(
         cleanups,
         %ItemDefinition{on_unequip: nil},
         _card_slot,
         _item,
         _inputs,
         _worn_ordinal
       ),
       do: cleanups

  defp install_unequip_cleanup(
         cleanups,
         %ItemDefinition{on_unequip: program},
         card_slot,
         item,
         inputs,
         worn_ordinal
       ) do
    row_id = script_row_id!(item)

    cleanup = %{refine: item.refine, source_order: {worn_ordinal, card_slot || -1}}

    cleanup =
      if EquipScript.reads_current_state?(program),
        do: Map.put(cleanup, :program, program),
        else: Map.put(cleanup, :effects, EquipScript.evaluate(program, inputs).effects)

    Map.put(cleanups, {row_id, card_slot}, cleanup)
  end

  defp script_row_id!(%{id: id}) when is_integer(id) and id > 0, do: id

  defp script_row_id!(item) do
    raise ArgumentError,
          "worn item with a put-on or unequip script requires a persistent positive row id, " <>
            "got: #{inspect(item.id)} for item #{inspect(item.nameid)}"
  end

  defp card_sources(item, %ItemDefinition{} = item_def) do
    item
    |> in_range_card_ids(item_def)
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {0, _slot} -> []
      {card_id, slot} -> resolve_card(card_id, slot)
    end)
  end

  defp in_range_card_ids(item, %ItemDefinition{slots: slots}) do
    [:card0, :card1, :card2, :card3]
    |> Enum.take(bounded_card_slots(slots))
    |> Enum.map(&Map.fetch!(item, &1))
  end

  defp bounded_card_slots(slots), do: slots |> max(0) |> min(4)

  defp resolve_card(card_id, slot) do
    case ItemManagement.get_item_by_id(card_id) do
      {:ok, %ItemDefinition{type: :card} = card_def} -> [{card_def, slot}]
      _ -> []
    end
  end

  defp autobonus_source_identity(item_id, nil), do: {:host, item_id}
  defp autobonus_source_identity(item_id, card_slot), do: {:card, card_slot, item_id}

  defp install_autobonuses(
         [],
         registrations,
         _source_identity,
         _source_item_id,
         _item,
         _inputs,
         _worn_ordinal
       ),
       do: registrations

  defp install_autobonuses(
         autobonuses,
         registrations,
         source_identity,
         source_item_id,
         item,
         inputs,
         worn_ordinal
       ) do
    row_id = registration_row_id!(item)

    Enum.reduce(autobonuses, registrations, fn %{lexical_slot: lexical_slot} = autobonus, acc ->
      autobonus = Map.delete(autobonus, :lexical_slot)
      secondary = EquipScript.evaluate(autobonus.secondary, inputs)

      registration =
        Map.merge(autobonus, %{
          item_id: source_item_id,
          source_identity: source_identity,
          refine: item.refine,
          source_order: {worn_ordinal, lexical_slot},
          secondary_effects: secondary.effects
        })

      Map.put(acc, {row_id, lexical_slot}, registration)
    end)
  end

  # Numbers each autobonus statement of a program in lexical order (a branch's
  # then-part before its else-part), continuing from `next_slot`, whether or not
  # its condition holds when the program runs.
  defp number_autobonuses(program, next_slot) do
    Enum.map_reduce(program, next_slot, fn
      {:autobonus, spec, rate, duration}, slot ->
        {{:autobonus, Map.put(spec, :lexical_slot, slot), rate, duration}, slot + 1}

      {:if, condition, then_branch, else_branch}, slot ->
        {then_branch, slot} = number_autobonuses(then_branch, slot)
        {else_branch, slot} = number_autobonuses(else_branch, slot)
        {{:if, condition, then_branch, else_branch}, slot}

      instruction, slot ->
        {instruction, slot}
    end)
  end

  defp registration_row_id!(%{id: id}) when is_integer(id) and id > 0, do: id

  defp registration_row_id!(item) do
    raise ArgumentError,
          "worn item with autobonus registrations requires a persistent positive row id, " <>
            "got: #{inspect(item.id)} for item #{inspect(item.nameid)}"
  end

  defp empty_equipment_bonuses do
    %{
      atk: 0,
      ammo_atk: 0,
      rh_range: 0,
      lh_range: 0,
      def: 0,
      matk: 0,
      wmatk_min: 0,
      wmatk_max: 0,
      aspd_rate: 100,
      patk: 0,
      smatk: 0,
      res: 0,
      mres: 0,
      overrefine_band: 0,
      refine_def: 0
    }
  end

  defp finalize_equipment_bonuses(bonuses) do
    bonuses
    |> Map.update!(:def, &(&1 + div(bonuses.refine_def + 50, 100)))
    |> Map.delete(:refine_def)
  end

  # Script keys (`:str`, `:hit`, `:critical`, ...) are not pre-seeded in the
  # accumulator, so each bonus is merged with `Map.update/4`; downstream readers
  # all use `Map.get(..., 0)`. Numeric bonuses sum except for non-stackable
  # destinations, while constant-valued destinations use last-source-wins.

  defp equip_script_inputs(progression, stat_params, refine) do
    %{
      refine: refine,
      base_level: progression.base_level,
      job_level: progression.job_level,
      learned_skills: progression.learned_skills,
      stats: stat_params,
      job_id: progression.job_id
    }
  end

  # Repeats a card-like source's stat bonuses under `{:card, stat}`, so they can
  # be told apart from a worn item's own.
  defp mark_card_stats(modifiers) do
    for {stat, value} <- modifiers, stat in [:all_stats | @stat_param_keys], into: modifiers do
      {{:card, stat}, value}
    end
  end

  defp merge_equip_modifiers(acc, modifiers) do
    Enum.reduce(modifiers, acc, fn {key, value}, acc -> merge_equip_bonus(acc, key, value) end)
  end

  defp merge_equip_bonus(acc, {:granted_skill, _} = key, level),
    do: Map.update(acc, key, level, &max(&1, level))

  defp merge_equip_bonus(acc, :get_zeny, {rate, _bonus_amount} = bonus) do
    case Map.get(acc, :get_zeny, {0, 0}) do
      {current_rate, _current_amount} when rate > current_rate -> Map.put(acc, :get_zeny, bonus)
      _current -> acc
    end
  end

  defp merge_equip_bonus(acc, key, value) when is_number(value) do
    cond do
      BonusKeys.overwrite_destination?(key) -> Map.put(acc, key, value)
      BonusKeys.bitwise_destination?(key) -> Map.update(acc, key, value, &Bitwise.bor(&1, value))
      BonusKeys.max_destination?(key) -> Map.update(acc, key, value, &max(&1, value))
      BonusKeys.min_destination?(key) -> Map.update(acc, key, min(0, value), &min(&1, value))
      BonusKeys.capped_rate_destination?(key) -> accumulate_capped_rate(acc, key, value)
      true -> Map.update(acc, key, value, &(&1 + value))
    end
  end

  defp merge_equip_bonus(acc, key, value), do: Map.put(acc, key, value)

  defp accumulate_capped_rate(acc, key, value),
    do: Map.put(acc, key, BonusKeys.accumulate_capped_rate(Map.get(acc, key), value))

  # Splits the folded equipment accumulator into its numeric bonus map (stored on
  # `modifiers.equipment`) and the granted-skills map. `{:granted_skill, id}` is
  # the reserved channel the `on_equip` `skill` command folds into with `max`
  # semantics; these keys never reach the numeric bonus readers.
  @spec split_granted_skills(map()) :: {map(), %{integer() => non_neg_integer()}}
  defp split_granted_skills(accumulator) do
    {granted_pairs, bonus_pairs} =
      Enum.split_with(accumulator, fn
        {{:granted_skill, _id}, _level} -> true
        _ -> false
      end)

    granted = Map.new(granted_pairs, fn {{:granted_skill, id}, level} -> {id, level} end)
    {Map.new(bonus_pairs), granted}
  end

  defp accumulate_item_bonus(acc, %ItemDefinition{type: :ammo} = item, _refine) do
    acc
    |> Map.update!(:ammo_atk, &(&1 + item.attack))
    |> Map.put(:ammo_subtype, item.subtype)
    |> Map.update!(:def, &(&1 + item.defense))
    |> Map.update!(:matk, &(&1 + item.magic_attack))
  end

  # Weapon MATK variance is weapon MATK times weapon level divided by ten.
  defp accumulate_item_bonus(
         acc,
         %ItemDefinition{weapon_level: level, magic_attack: matk} = item,
         refine
       )
       when not is_nil(level) and matk > 0 do
    variance = div(matk * level, 10)

    acc = %{
      acc
      | atk: acc.atk + item.attack,
        def: acc.def + item.defense,
        wmatk_min: acc.wmatk_min + (matk - variance),
        wmatk_max: acc.wmatk_max + (matk + variance)
    }

    apply_refine_bonus(acc, item, refine)
  end

  defp accumulate_item_bonus(acc, %ItemDefinition{} = item, refine) do
    acc = %{
      acc
      | atk: acc.atk + item.attack,
        def: acc.def + item.defense,
        matk: acc.matk + item.magic_attack
    }

    apply_refine_bonus(acc, item, refine)
  end

  defp apply_refine_bonus(acc, _item_def, refine) when refine <= 0, do: acc

  defp apply_refine_bonus(
         acc,
         %ItemDefinition{type: :weapon, weapon_level: item_level} = item,
         refine
       ) do
    case RefineDatabase.level_info(:weapon, item_level, refine) do
      nil ->
        acc

      %{bonus: bonus, randombonus_max: randombonus_max} ->
        acc
        |> Map.put(:atk, acc.atk + div(bonus, 100))
        |> apply_weapon_matk_refine(item.subtype, bonus)
        |> Map.update!(:overrefine_band, &(&1 + div(randombonus_max, 100)))
        |> apply_weapon_rider(item_level, refine)
    end
  end

  defp apply_refine_bonus(acc, %ItemDefinition{type: :armor, armor_level: item_level}, refine) do
    case RefineDatabase.level_info(:armor, item_level, refine) do
      nil ->
        acc

      %{bonus: bonus} ->
        acc
        |> Map.update!(:refine_def, &(&1 + bonus))
        |> apply_armor_rider(item_level, refine)
    end
  end

  defp apply_refine_bonus(acc, %ItemDefinition{}, _refine), do: acc

  # ponytail: enchantgrade multiplication is deferred until grade bonuses exist;
  # refine bonuses are applied unmultiplied for now.
  defp apply_weapon_matk_refine(acc, :bow, _bonus), do: acc

  defp apply_weapon_matk_refine(acc, _subtype, bonus) do
    matk_bonus = div(bonus, 100)
    %{acc | wmatk_min: acc.wmatk_min + matk_bonus, wmatk_max: acc.wmatk_max + matk_bonus}
  end

  defp apply_weapon_rider(acc, 5, refine) do
    %{acc | patk: acc.patk + refine * 2, smatk: acc.smatk + refine * 2}
  end

  defp apply_weapon_rider(acc, _item_level, _refine), do: acc

  defp apply_armor_rider(acc, 2, refine) do
    %{acc | res: acc.res + refine * 2, mres: acc.mres + refine * 2}
  end

  defp apply_armor_rider(acc, _item_level, _refine), do: acc
end
