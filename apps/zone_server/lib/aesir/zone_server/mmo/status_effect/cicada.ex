defmodule Aesir.ZoneServer.Mmo.StatusEffect.Cicada do
  @moduledoc """
  The Cicada block: the damage step after the blockers in which Cicada Skin
  Sheeding (`sc_utsusemi`) and Mirror Image (`sc_bunsinjyutsu`) evade a weapon
  hit that still deals damage, identical in renewal and pre-renewal.

  A weapon hit (`DamageShared.weapon_hit?/1`) whose skill does not ignore
  Cicada is evaded when the holder holds a charge (`val2`) of either status
  that no other evaded hit holds. The evasion holds one charge of each such
  status under the hit's ticket (`t:reservation/0`), against that entry's
  generation, so an entry cast later starts with all its charges free. The
  charge itself is spent later, by the holder's own session, after the
  block's counter stage: on the entry the ticket holds, or on the entry the
  stage cast in place of the one it started from, which then holds that
  entry's other tickets too (`open_stage/3`). A ticket whose entry was
  replaced otherwise already lost its charge, so it is only dropped.

  `block/5` hands a reserved block to the holder's session (`t:block/0`, one
  cast, never a call). There the holder runs its counter stage inline (its
  when-hit autocasts, then the attacker's attack autobonuses, then its
  when-hit autobonuses), then a reserved Cicada Skin Sheeding charge plays the
  storm kick effect and pushes the holder its `val3` cells away from the
  attacker's cell, from the cell it stands on then (`push_distance/2`), then
  `spend/3` takes the charges, ending a status on its last. A hit without an
  equipment-proc spec (`:proc`) carries no attacker cell and is not pushed.

  Every change to the tickets of both statuses runs under one claim per
  holder (`StatusStorage.with_claim/4`), so concurrent hits equal a serial
  order of those hits.
  """
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.StatusEffect.Notifications
  alias Aesir.ZoneServer.Mmo.StatusEffect.Removal
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.SpecialEffect
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @statuses [utsusemi: :sc_utsusemi, bunsinjyutsu: :sc_bunsinjyutsu]

  @typedoc """
  The entries one evaded hit holds a charge of under its `ticket`, nil for a
  status it holds none of; Cicada Skin Sheeding's pushes the holder its
  `val3` cells. The stamp identifies the holder's map and epoch at evasion,
  tagged `:detached_only` if the holder was loading.
  """
  @type reservation :: %{
          required(:utsusemi) => StatusEntry.t() | nil,
          required(:bunsinjyutsu) => StatusEntry.t() | nil,
          required(:ticket) => reference(),
          required(:stamp) =>
            {String.t(), non_neg_integer()}
            | {String.t(), non_neg_integer(), :detached_only}
            | nil
        }

  @typedoc "An evaded hit and the charges it reserved."
  @type evasion :: {:evaded, reservation()}

  @typedoc """
  A reserved block as the holder's session receives it: the reservation, the
  attacker's cell and push options (nil cell without an equipment-proc spec),
  and the attacker with the block's proc event for the counter stage (nil event
  when the attacker is dead or the hit carries no spec) and the session
  messages activating the attack autobonuses it rolled
  (`activate_attack_bonuses/1`).
  """
  @type block :: %{
          required(:reservation) => reservation(),
          required(:from) => {integer(), integer()} | nil,
          required(:opts) => keyword(),
          required(:swing) => reference() | nil,
          optional(:resume) => {pid(), reference()},
          required(:attacker) => {Unit.unit_type(), integer()} | nil,
          required(:event) => map() | nil,
          required(:attack_bonuses) => [EquipProcDispatch.proc_message()]
        }

  @typedoc """
  The attacker's side of a block's counter stage: its proc event and the
  attack autobonus messages it rolled, or nil when it runs none.
  """
  @type counter :: {map(), [EquipProcDispatch.proc_message()]} | nil

  @doc """
  Evades one hit for the holder when it qualifies and holds an unreserved
  charge, reserving the charges: the `t:evasion/0`, or `:pass` to let the hit
  through untouched.
  """
  @spec evade(Unit.unit_type(), integer(), map()) :: :pass | evasion()
  def evade(unit_type, unit_id, hit_info) do
    if DamageShared.weapon_hit?(hit_info) and not ignores_cicada?(hit_info) do
      reserve_both(unit_type, unit_id)
    else
      :pass
    end
  end

  @doc """
  Hands an evaded hit's block to the holder's session, after the attacker's
  additional stage ran, with the attacker's side of its counter stage
  (`t:counter/0`). A holder without its own session (a homunculus, an
  unregistered unit) settles in place: the attack autobonuses, the push
  through `Knockback.request_blow/5`, then the spend. When the off-hand needs to
  wait, a live player receives the resume address and the caller receives its
  pid and the matching token.
  """
  @spec block(Unit.unit_type(), integer(), reservation(), map(), counter(), boolean()) ::
          :ok | {:await, pid(), reference()}
  def block(unit_type, unit_id, reservation, hit_info, counter, wait_for_player? \\ false) do
    {from, opts} = attacker_cell(hit_info)
    {event, attack_bonuses} = counter || {nil, []}

    block = %{
      reservation: reservation,
      from: from,
      opts: opts,
      swing: hit_info[:swing],
      attacker: attacker_ref(hit_info),
      event: event,
      attack_bonuses: attack_bonuses
    }

    with {:ok, {_module, _holder, pid}}
         when unit_type in [:player, :mob] and is_pid(pid) <-
           UnitRegistry.get_unit(unit_type, unit_id),
         true <- not wait_for_player? or Process.alive?(pid) do
      dispatch_block(pid, block, wait_for_player? and unit_type == :player)
    else
      _no_session -> settle_without_session(unit_type, unit_id, block)
    end
  end

  defp settle_without_session(unit_type, unit_id, block) do
    :ok = activate_attack_bonuses(block)

    with distance when is_integer(distance) <-
           push_distance({unit_type, unit_id}, block.reservation),
         {_x, _y} = from <- block.from do
      Knockback.request_blow(unit_type, unit_id, from, distance, block.opts)
    end

    spend(unit_type, unit_id, block.reservation)
  end

  defp dispatch_block(pid, block, false),
    do: GenServer.cast(pid, {:combat, {:cicada_block, block}})

  defp dispatch_block(pid, block, true) do
    token = make_ref()
    GenServer.cast(pid, {:combat, {:cicada_block, Map.put(block, :resume, {self(), token})}})
    {:await, pid, token}
  end

  @doc """
  The cells a block's reserved Cicada Skin Sheeding charge pushes the holder,
  after playing the storm kick effect on it; nil, with no effect, for a block
  that reserved only Mirror Image.
  """
  @spec push_distance({Unit.unit_type(), integer()}, reservation()) :: non_neg_integer() | nil
  def push_distance(_unit, %{utsusemi: nil}), do: nil

  def push_distance(unit, %{utsusemi: %StatusEntry{val3: distance}}) do
    :ok = SpecialEffect.play(unit, :stormkick4, :area)
    distance
  end

  @doc """
  Activates the attack autobonuses a block's attacker rolled, in the
  attacker's own session. The holder sends them after its when-hit autocasts
  and before its when-hit autobonuses, the counter stage's order.
  """
  @spec activate_attack_bonuses(block()) :: :ok
  def activate_attack_bonuses(%{
        attacker: {:player, attacker_id},
        attack_bonuses: [_ | _] = bonuses
      }) do
    with {:ok, pid} <- UnitRegistry.get_player_pid(attacker_id),
         do: Enum.each(bonuses, &GenServer.cast(pid, &1))

    :ok
  end

  def activate_attack_bonuses(_block), do: :ok

  @doc """
  Opens the settlement of a block in the holder's session, before its counter
  stage. Until `spend/3`, an entry cast in place of the one held now is that
  entry refreshed: the tickets holding the old entry hold it, and so does the
  block's own charge when the block spends it (a Cicada Skin Sheeding the
  block holds, any Mirror Image).
  """
  @spec open_stage(Unit.unit_type(), integer(), reservation()) :: :ok
  def open_stage(unit_type, unit_id, reservation) do
    StatusStorage.with_claim(unit_type, unit_id, :cicada, fn ->
      Enum.each(@statuses, &open_status(unit_type, unit_id, reservation, &1))
    end)

    :ok
  end

  defp open_status(unit_type, unit_id, %{ticket: ticket} = reservation, {key, status_id}) do
    from = generation(StatusStorage.get_status(unit_type, unit_id, status_id))
    spends_refresh? = spends_refresh?(status_id, reservation[key])

    StatusStorage.update_charge_ledger(unit_type, unit_id, status_id, fn ledger ->
      stale? = Map.get(ledger.tickets, ticket, :none) != from
      {:ok, %{ledger | stage: {ticket, from, if(spends_refresh? and stale?, do: 1, else: 0)}}}
    end)
  end

  @doc """
  Drops a block's tickets and spends its charges, one per status, ending a
  status on its last: the entry a ticket holds, or the entry the block's
  counter stage cast in place of the one `open_stage/3` started from, which
  then takes over that entry's other tickets. A Mirror Image the stage cast
  is spent though the block held none; a Cicada Skin Sheeding only when it
  held one.
  """
  @spec spend(Unit.unit_type(), integer(), reservation()) :: :ok
  def spend(unit_type, unit_id, reservation) do
    StatusStorage.with_claim(unit_type, unit_id, :cicada, fn ->
      Enum.each(@statuses, &spend_status(unit_type, unit_id, reservation, &1))
    end)

    :ok
  end

  @doc "Releases an unavailable holder's orphaned block without spending a replacement's charges."
  @spec release(integer(), reservation()) :: :ok
  def release(player_id, %{ticket: ticket}) do
    StatusStorage.with_claim(:player, player_id, :cicada, fn ->
      Enum.each(@statuses, &release_status(player_id, ticket, &1))
    end)
  end

  defp release_status(player_id, ticket, {_key, status_id}) do
    StatusStorage.update_charge_ledger(:player, player_id, status_id, fn ledger ->
      stage = if match?({^ticket, _, _}, ledger.stage), do: nil, else: ledger.stage
      {:ok, %{ledger | tickets: Map.delete(ledger.tickets, ticket), stage: stage}}
    end)
  end

  defp spend_status(unit_type, unit_id, %{ticket: ticket} = reservation, {key, status_id}) do
    current = generation(StatusStorage.get_status(unit_type, unit_id, status_id))
    spends_refresh? = spends_refresh?(status_id, reservation[key])
    settle = &settle(&1, ticket, current, spends_refresh?)

    if StatusStorage.update_charge_ledger(unit_type, unit_id, status_id, settle),
      do: spend_charge(unit_type, unit_id, status_id)
  end

  defp settle(%{tickets: tickets, stage: stage}, ticket, current, spends_refresh?) do
    {own, tickets} = Map.pop(tickets, ticket, :none)

    case stage do
      {^ticket, from, _own} when current != nil and current != from ->
        {spends_refresh?, %{tickets: retag(tickets, from, current), stage: nil}}

      _not_refreshed ->
        {current != nil and own == current, %{tickets: tickets, stage: nil}}
    end
  end

  defp retag(tickets, from, to),
    do: Map.new(tickets, fn {ticket, held} -> {ticket, if(held == from, do: to, else: held)} end)

  defp spends_refresh?(:sc_bunsinjyutsu, _reserved), do: true
  defp spends_refresh?(:sc_utsusemi, reserved), do: reserved != nil

  defp generation(%StatusEntry{generation: generation}), do: generation
  defp generation(nil), do: nil

  defp ignores_cicada?(%{skill_id: skill_id}) when is_integer(skill_id),
    do: match?({:ok, %{ignore_cicada: true}}, Catalog.by_id(skill_id))

  defp ignores_cicada?(_hit_info), do: false

  defp reserve_both(unit_type, unit_id) do
    StatusStorage.with_claim(unit_type, unit_id, :cicada, fn ->
      utsusemi = StatusStorage.get_status(unit_type, unit_id, :sc_utsusemi)
      mirror = StatusStorage.get_status(unit_type, unit_id, :sc_bunsinjyutsu)

      if utsusemi || mirror do
        stamp = holder_stamp(unit_type, unit_id)
        ticket = make_ref()

        %{
          utsusemi: reserve(unit_type, unit_id, utsusemi, ticket),
          bunsinjyutsu: reserve(unit_type, unit_id, mirror, ticket),
          ticket: ticket,
          stamp: stamp
        }
        |> evasion()
      else
        :pass
      end
    end)
  end

  defp evasion(%{utsusemi: nil, bunsinjyutsu: nil}), do: :pass
  defp evasion(reservation), do: {:evaded, reservation}

  defp holder_stamp(unit_type, unit_id) do
    case UnitRegistry.get_unit(unit_type, unit_id) do
      {:ok, {_, %{map_name: map, deferred_epoch: epoch, pending_map_load: load}, _}}
      when not is_nil(load) ->
        {map, epoch, :detached_only}

      {:ok, {_, %{map_name: map, deferred_epoch: epoch}, _}} ->
        {map, epoch}

      _no_stamp ->
        nil
    end
  end

  defp reserve(_type, _id, nil, _ticket), do: nil

  defp reserve(unit_type, unit_id, %StatusEntry{} = entry, ticket) do
    if StatusStorage.update_charge_ledger(
         unit_type,
         unit_id,
         entry.type,
         &hold(&1, ticket, entry.generation, entry.val2)
       ),
       do: entry
  end

  # While a block settles, an entry cast in place of the one it started from
  # is that one refreshed: its tickets and the block's own charge hold it too.
  defp hold(%{tickets: tickets, stage: stage} = ledger, ticket, generation, charges) do
    {holds, held} =
      case stage do
        {_ticket, from, own} when from != generation -> {from, held(tickets, from) + own}
        _no_refresh -> {generation, held(tickets, generation)}
      end

    if held < charges,
      do: {true, %{ledger | tickets: Map.put(tickets, ticket, holds)}},
      else: {false, ledger}
  end

  defp held(tickets, generation),
    do: Enum.count(tickets, fn {_ticket, held} -> held == generation end)

  defp spend_charge(unit_type, unit_id, status_id) do
    case StatusStorage.get_status(unit_type, unit_id, status_id) do
      nil ->
        :ok

      %StatusEntry{val2: charges} = entry when charges <= 1 ->
        unless Removal.remove_status_if_current(unit_type, unit_id, status_id, entry),
          do: spend_charge(unit_type, unit_id, status_id)

      %StatusEntry{val2: charges} = entry ->
        spent = %{entry | val2: charges - 1}

        if StatusStorage.replace_status_if_current(unit_type, unit_id, status_id, entry, spent),
          do: Notifications.notify_mob_status_write(unit_type, unit_id, status_id, :apply),
          else: spend_charge(unit_type, unit_id, status_id)
    end
  end

  defp attacker_cell(%{proc: %{attacker: %{position: {_x, _y} = from} = attacker}}),
    do: {from, [source_boss?: Map.get(attacker, :class) == :boss]}

  defp attacker_cell(_hit_info), do: {nil, []}

  defp attacker_ref(%{proc: %{attacker: %{unit_type: type, unit_id: id}}}), do: {type, id}
  defp attacker_ref(_hit_info), do: nil
end
