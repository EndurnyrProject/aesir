defmodule Aesir.ZoneServer.Party.Manager do
  @moduledoc """
  Facade owning the `{:party, party_id}` Horde entry, mirroring
  `Aesir.Commons.SessionManager`'s shape (design "Runtime state (zone_server)").

  The `parties` table plus `characters.party_id` are the persistence source of
  truth; the entry is the runtime working copy, lazily rebuilt from the DB via
  `ensure_started/1`. Covers lifecycle (create/rebuild/lookup/disband),
  membership mutations (join/leave/kick/leader transfer/options), and
  presence/level-spread tracking (`push_map_change/3`, `set_online/3`).

  Every change goes to the members as a `{:social, event}` message, sent once to
  the session of each one that is online.
  """

  import Ecto.Query

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.Metrics
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.Party
  alias Aesir.Repo
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Party.State
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents
  alias Ecto.Changeset

  @typep persist_error :: :not_found | :unconfirmed | Changeset.t()
  @typep party_changes :: %{
           optional(:leader_char_id) => non_neg_integer(),
           optional(:exp_share) => boolean(),
           optional(:item_pickup_share) => boolean()
         }
  @typep event ::
           {:party_updated, State.t()}
           | {:party_member_updated, non_neg_integer(), Member.t()}
           | {:party_disbanded, non_neg_integer(), String.t()}

  @doc """
  Creates a party led by `leader_character`, persists it (party row + the
  leader's `characters.party_id`) inside one transaction, and starts its
  runtime entry with the leader marked online.
  """
  @spec create(String.t(), Character.t()) :: {:ok, State.t()} | {:error, term()}
  def create(name, %Character{} = leader_character) do
    multi =
      Ecto.Multi.new()
      |> Ecto.Multi.insert(
        :party,
        Party.changeset(%Party{}, %{name: name, leader_char_id: leader_character.id})
      )
      |> Ecto.Multi.update(:leader, fn %{party: party} ->
        Character.changeset(leader_character, %{party_id: party.id})
      end)

    case Repo.transaction(multi) do
      {:ok, %{party: party}} ->
        record_event("created")
        leader_member = Member.from_character(leader_character, true)

        finish_create(party, [leader_member])

      {:error, :party, changeset, _changes} ->
        map_party_error(changeset)

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  @spec finish_create(Party.t(), [Member.t()]) :: {:ok, State.t()} | {:error, term()}
  defp finish_create(party, members) do
    state = build_state(party, members)

    case start_entry(key: {:party, party.id}, value: state) do
      :ok -> {:ok, state}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Ensures `{:party, party_id}` has a live entry, rebuilding it from the DB
  (party row + every `Character` row where `party_id` matches, all offline
  until each member's session pushes presence) when none is running.
  Idempotent -- a no-op returning the existing state if one already is.

  Never rebuilds on `:unconfirmed`: a node that does not answer may run the entry.
  """
  @spec ensure_started(non_neg_integer()) :: {:ok, State.t()} | {:error, term()}
  def ensure_started(party_id) do
    case Entry.find({:party, party_id}) do
      {_pid, %State{} = state} -> {:ok, state}
      nil -> rebuild_or_fetch(party_id)
      :unconfirmed -> {:error, :unconfirmed}
    end
  end

  defp rebuild_or_fetch(party_id) do
    case rebuild(party_id) do
      {:error, :already_registered} -> get(party_id)
      other -> other
    end
  end

  defp rebuild(party_id) do
    case Repo.get(Party, party_id) do
      nil ->
        {:error, :not_found}

      party ->
        members =
          party_id
          |> characters_query()
          |> Repo.all()
          |> Enum.map(&Member.from_character/1)

        finish_create(party, members)
    end
  end

  @doc """
  Reads the live entry for `party_id` without rebuilding it.
  """
  @spec get(non_neg_integer()) :: {:ok, State.t()} | {:error, :not_found}
  def get(party_id) do
    case Horde.Registry.lookup(Cluster.registry(), {:party, party_id}) do
      [{_pid, %State{} = state}] -> {:ok, state}
      [] -> {:error, :not_found}
    end
  end

  @doc "The process holding the live entry of `party_id`, on any node."
  @spec owner(non_neg_integer()) :: {:ok, pid()} | {:error, :not_found | :unconfirmed}
  def owner(party_id), do: Entry.owner({:party, party_id})

  @doc """
  Sends `message` once to the session of every party member, on any node.
  Offline members are skipped. An entry lost with its node is rebuilt first, so
  the members still online keep hearing each other.

  Must not be called from inside the entry. A message is dropped when the entry
  does not answer.
  """
  @spec deliver(pos_integer(), term()) :: :ok
  def deliver(party_id, message) do
    case current(party_id) do
      {:ok, state} -> send_each(state, message)
      {:error, _reason} -> :ok
    end
  end

  @doc """
  Reads the party from its entry, rebuilt if it was lost. The copy `get/1` reads
  can still miss a new party, or list a member that was just removed, when the
  entry runs on another node. An entry that does not answer is `:unconfirmed`.
  """
  @spec current(pos_integer()) :: {:ok, State.t()} | {:error, term()}
  def current(party_id) do
    with {:ok, _published} <- ensure_started(party_id),
         {:ok, pid} <- owner(party_id),
         do: {:ok, Entry.value(pid)}
  catch
    :exit, _ -> {:error, :unconfirmed}
  end

  @doc """
  Disbands a party: resets `party_id` to `0` for every member row and deletes
  the `Party` row in one DB transaction, sends
  `{:social, {:party_disbanded, party_id, reason}}` to those members, and stops
  the entry.
  """
  @spec disband(non_neg_integer(), String.t()) :: :ok | {:error, persist_error()}
  def disband(party_id, reason) do
    case owner(party_id) do
      {:ok, pid} ->
        try do
          case Entry.get_and_update(pid, &disband_reply(party_id, &1)) do
            {:ok, state} ->
              notify(state, {:party_disbanded, party_id, reason})
              stop_entry(pid)
              :ok

            {:error, _reason} = error ->
              error
          end
        catch
          :exit, _ -> {:error, :not_found}
        end

      {:error, _reason} = error ->
        error
    end
  end

  defp disband_reply(party_id, state) do
    case delete_party_and_reset_members(party_id) do
      :ok ->
        record_event("disbanded")
        {{:ok, state}, state}

      {:error, reason} ->
        {{:error, reason}, state}
    end
  end

  @spec delete_party_and_reset_members(non_neg_integer()) :: :ok | {:error, persist_error()}
  defp delete_party_and_reset_members(party_id) do
    multi =
      Ecto.Multi.new()
      |> Ecto.Multi.update_all(:reset_members, characters_query(party_id), set: [party_id: 0])
      |> Ecto.Multi.run(:party, fn repo, _changes ->
        case repo.get(Party, party_id) do
          nil -> {:error, :not_found}
          party -> repo.delete(party)
        end
      end)

    case Repo.transaction(multi) do
      {:ok, _changes} -> :ok
      {:error, _step, reason, _changes} -> {:error, reason}
    end
  end

  @doc """
  Adds `character` to `party_id`, re-validating inside the entry that the
  party is not full (`Party.State.full?/1`) and that no existing member
  shares `character.account_id` (design "Same-account rule"). Persists
  `characters.party_id` and broadcasts `{:social, {:party_updated, state}}` on
  success; leaves the state and the character's row untouched on failure.

  `owner` is the entry an accepted invite named. The invitee's node may not know
  the party yet, and then adds the member there.
  """
  @spec add_member(non_neg_integer(), Character.t(), pid() | nil) ::
          {:ok, State.t()} | {:error, :party_full | :same_account | persist_error()}
  def add_member(party_id, %Character{} = character, owner \\ nil) do
    mutate(party_id, Entry.owner({:party, party_id}, owner), &add_member_reply(character, &1))
  end

  defp add_member_reply(character, state) do
    cond do
      State.full?(state) ->
        {{:error, :party_full}, state}

      same_account_member?(state, character.account_id) ->
        {{:error, :same_account}, state}

      true ->
        case persist_add_member(state.party_id, character) do
          :ok ->
            record_event("joined")
            new_state = put_member(state, character)
            {{:ok, new_state}, new_state}

          {:error, reason} ->
            {{:error, reason}, state}
        end
    end
  end

  defp same_account_member?(state, account_id) do
    member_account_ids =
      state.members
      |> Map.keys()
      |> account_ids_by_char_id()

    State.same_account?(member_account_ids, account_id)
  end

  @spec account_ids_by_char_id([non_neg_integer()]) ::
          %{optional(non_neg_integer()) => non_neg_integer()}
  defp account_ids_by_char_id(char_ids) do
    Character
    |> where([c], c.id in ^char_ids)
    |> select([c], {c.id, c.account_id})
    |> Repo.all()
    |> Map.new()
  end

  @spec persist_add_member(non_neg_integer(), Character.t()) :: :ok | {:error, Changeset.t()}
  defp persist_add_member(party_id, character) do
    case Repo.update(Character.changeset(character, %{party_id: party_id})) do
      {:ok, _character} -> :ok
      {:error, changeset} -> {:error, changeset}
    end
  end

  defp put_member(%State{} = state, character) do
    member = Member.from_character(character, true)

    %State{state | members: Map.put(state.members, character.id, member)}
  end

  @doc """
  Removes `char_id` from `party_id`, resets its `characters.party_id` to `0`,
  persists, and broadcasts `{:social, {:party_updated, state}}`. Removing the leader
  disbands the party instead (design "Leader leaves"), delegating to
  `disband/2`. The leader check is made against live entry state, so it
  cannot be fooled by a stale read racing a concurrent leadership transfer.
  """
  @spec remove_member(non_neg_integer(), non_neg_integer()) ::
          :ok | {:ok, State.t()} | {:error, :not_member | persist_error()}
  def remove_member(party_id, char_id) do
    case mutate(party_id, &remove_member_reply(char_id, &1, "left")) do
      {:disband, reason} -> disband(party_id, reason)
      other -> other
    end
  end

  defp remove_member_reply(char_id, %State{} = state, event) do
    cond do
      char_id == state.leader_char_id ->
        {{:disband, "leader_left"}, state}

      Map.has_key?(state.members, char_id) ->
        case persist_remove_member(char_id) do
          :ok ->
            record_event(event)
            new_state = %State{state | members: Map.delete(state.members, char_id)}
            {{:ok, new_state}, new_state}

          {:error, reason} ->
            {{:error, reason}, state}
        end

      true ->
        {{:error, :not_member}, state}
    end
  end

  @spec persist_remove_member(non_neg_integer()) :: :ok | {:error, Changeset.t()}
  defp persist_remove_member(char_id) do
    case Repo.get(Character, char_id) do
      nil ->
        :ok

      character ->
        case Repo.update(Character.changeset(character, %{party_id: 0})) do
          {:ok, _character} -> :ok
          {:error, changeset} -> {:error, changeset}
        end
    end
  end

  @doc """
  Leader-only kick of `target_char_id`. Works for an offline target (the DB
  write happens regardless of presence); the leader kicking themselves
  disbands the party (design "Kick"). Both the requester and target checks
  are made against live entry state.
  """
  @spec kick(non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          :ok | {:ok, State.t()} | {:error, :not_leader | :not_member | persist_error()}
  def kick(party_id, requester_char_id, target_char_id) do
    case mutate(party_id, &kick_reply(requester_char_id, target_char_id, &1)) do
      {:disband, reason} -> disband(party_id, reason)
      other -> other
    end
  end

  defp kick_reply(requester_char_id, target_char_id, %State{} = state) do
    if state.leader_char_id != requester_char_id do
      {{:error, :not_leader}, state}
    else
      remove_member_reply(target_char_id, state, "kicked")
    end
  end

  @doc """
  Leader-only leadership transfer to `target_char_id`, which must be an
  online member on the same map as the current leader (design "Leader
  transfer"). Swaps `leader_char_id`, persists, and broadcasts.
  """
  @spec transfer_leader(non_neg_integer(), non_neg_integer(), non_neg_integer()) ::
          {:ok, State.t()}
          | {:error, :not_leader | :not_member | :not_same_map | persist_error()}
  def transfer_leader(party_id, requester_char_id, target_char_id) do
    mutate(party_id, &transfer_leader_reply(requester_char_id, target_char_id, &1))
  end

  defp transfer_leader_reply(requester_char_id, target_char_id, %State{} = state) do
    cond do
      state.leader_char_id != requester_char_id ->
        {{:error, :not_leader}, state}

      not Map.has_key?(state.members, target_char_id) ->
        {{:error, :not_member}, state}

      not same_map_as_leader?(state, target_char_id) ->
        {{:error, :not_same_map}, state}

      true ->
        case persist_party(state.party_id, %{leader_char_id: target_char_id}) do
          :ok ->
            record_leader_change(state.leader_char_id, target_char_id)
            new_state = %State{state | leader_char_id: target_char_id}
            {{:ok, new_state}, new_state}

          {:error, reason} ->
            {{:error, reason}, state}
        end
    end
  end

  defp same_map_as_leader?(%State{} = state, target_char_id) do
    leader_member = Map.fetch!(state.members, state.leader_char_id)
    target_member = Map.fetch!(state.members, target_char_id)

    target_member.online and target_member.map_name == leader_member.map_name
  end

  @doc """
  Leader-only toggling of `exp_share` and `item_pickup_share`. Turning EXP
  sharing on is rejected with `{:error, :level_range}` when the online
  members' base-level spread exceeds `Config.party_share_level/0`; pickup
  sharing has no level-spread gate (design "Options").
  """
  @spec set_options(non_neg_integer(), non_neg_integer(), boolean(), boolean()) ::
          {:ok, State.t()} | {:error, :not_leader | :level_range | persist_error()}
  def set_options(party_id, requester_char_id, exp_share, item_pickup_share) do
    mutate(party_id, &set_options_reply(requester_char_id, exp_share, item_pickup_share, &1))
  end

  defp set_options_reply(requester_char_id, exp_share, item_pickup_share, %State{} = state) do
    cond do
      state.leader_char_id != requester_char_id ->
        {{:error, :not_leader}, state}

      exp_share and State.level_spread(state) > Config.party_share_level() ->
        {{:error, :level_range}, state}

      true ->
        case persist_party(state.party_id, %{
               exp_share: exp_share,
               item_pickup_share: item_pickup_share
             }) do
          :ok ->
            new_state = %State{
              state
              | exp_share: exp_share,
                item_pickup_share: item_pickup_share
            }

            {{:ok, new_state}, new_state}

          {:error, reason} ->
            {{:error, reason}, state}
        end
    end
  end

  @doc """
  Pushes `char_id`'s new `map_name` into the entry. Map changes don't affect
  the level-range gate, so `exp_share` is left untouched (design
  "Level/presence tracking").
  """
  @spec push_map_change(non_neg_integer(), non_neg_integer(), String.t()) ::
          {:ok, State.t()} | {:error, :not_member | :not_found}
  def push_map_change(party_id, char_id, map_name) do
    mutate(party_id, fn state ->
      update_member(
        state,
        char_id,
        fn %Member{} = member -> %Member{member | map_name: map_name} end,
        check_spread?: false
      )
    end)
  end

  @doc """
  Pushes `char_id`'s `online` flag into the entry. Recomputes the online
  level spread and auto-disables `exp_share` if the spread exceeds
  `Config.party_share_level/0`. Never re-enables `exp_share`; re-enabling is
  a manual leader action via `set_options/4`.
  """
  @spec set_online(non_neg_integer(), non_neg_integer(), boolean()) ::
          {:ok, State.t()} | {:error, :not_member | persist_error()}
  def set_online(party_id, char_id, online?) do
    mutate(party_id, fn state ->
      update_member(
        state,
        char_id,
        fn %Member{} = member -> %Member{member | online: online?} end,
        check_spread?: true
      )
    end)
  end

  @doc """
  Replaces one member's complete runtime snapshot in the live party entry.

  Changed snapshots emit `{:social, {:party_member_updated, party_id, member}}`;
  identical snapshots are a no-op. Only a base-level change that invalidates
  EXP sharing writes party persistence, disabling the option and emitting the
  existing `{:social, {:party_updated, state}}` event as well.
  """
  @spec sync_member(non_neg_integer(), non_neg_integer(), Member.t()) ::
          {:ok, State.t()} | {:error, :not_member | persist_error()}
  def sync_member(party_id, char_id, %Member{} = member) do
    case owner(party_id) do
      {:ok, pid} ->
        try do
          case Entry.get_and_update(pid, &replace_member_reply(&1, char_id, member)) do
            {:ok, :updated, state} ->
              notify(state, {:party_member_updated, party_id, member})
              {:ok, state}

            {:ok, :updated_party, state} ->
              notify(state, {:party_member_updated, party_id, member})
              notify(state, {:party_updated, state})
              {:ok, state}

            {:ok, :unchanged, state} ->
              {:ok, state}

            {:error, _reason} = error ->
              error
          end
        catch
          :exit, _ -> {:error, :unconfirmed}
        end

      {:error, _reason} = error ->
        error
    end
  end

  defp replace_member_reply(%State{} = state, char_id, member) do
    if member.char_id == char_id do
      replace_member(state, char_id, member)
    else
      {{:error, :not_member}, state}
    end
  end

  defp replace_member(%State{} = state, char_id, member) do
    case Map.fetch(state.members, char_id) do
      :error ->
        {{:error, :not_member}, state}

      {:ok, ^member} ->
        {{:ok, :unchanged, state}, state}

      {:ok, old_member} ->
        new_state = %State{state | members: Map.put(state.members, char_id, member)}

        new_state =
          if old_member.base_level == member.base_level,
            do: new_state,
            else: maybe_disable_share(new_state)

        sync_member_result(state, new_state)
    end
  end

  defp sync_member_result(%State{exp_share: exp_share}, %State{exp_share: exp_share} = new_state) do
    {{:ok, :updated, new_state}, new_state}
  end

  defp sync_member_result(old_state, %State{} = new_state) do
    case persist_party(new_state.party_id, %{exp_share: new_state.exp_share}) do
      :ok -> {{:ok, :updated_party, new_state}, new_state}
      {:error, reason} -> {{:error, reason}, old_state}
    end
  end

  defp update_member(%State{} = state, char_id, member_fun, check_spread?: check_spread?) do
    case Map.fetch(state.members, char_id) do
      :error ->
        {{:error, :not_member}, state}

      {:ok, member} ->
        candidate = %State{state | members: Map.put(state.members, char_id, member_fun.(member))}
        candidate = if check_spread?, do: maybe_disable_share(candidate), else: candidate
        finalize_member_update(state, candidate)
    end
  end

  defp maybe_disable_share(%State{exp_share: true} = state) do
    if State.level_spread(state) > Config.party_share_level() do
      %State{state | exp_share: false}
    else
      state
    end
  end

  defp maybe_disable_share(%State{} = state), do: state

  defp finalize_member_update(
         %State{exp_share: exp_share},
         %State{exp_share: exp_share} = new_state
       ) do
    {{:ok, new_state}, new_state}
  end

  defp finalize_member_update(old_state, %State{} = new_state) do
    case persist_party(new_state.party_id, %{exp_share: new_state.exp_share}) do
      :ok -> {{:ok, new_state}, new_state}
      {:error, reason} -> {{:error, reason}, old_state}
    end
  end

  @spec persist_party(non_neg_integer(), party_changes()) :: :ok | {:error, persist_error()}
  defp persist_party(party_id, changes) do
    case Repo.get(Party, party_id) do
      nil ->
        {:error, :not_found}

      party ->
        case Repo.update(Party.changeset(party, changes)) do
          {:ok, _party} -> :ok
          {:error, changeset} -> {:error, changeset}
        end
    end
  end

  defp record_leader_change(id, id), do: :ok
  defp record_leader_change(_previous, _current), do: record_event("leader_changed")

  defp record_event(event), do: Metrics.record(:"aesir.party.events", 1, %{event: event})

  # A change is announced to the members it found: the one it removes still hears
  # it, and the one it adds gets the roster when its own session attaches.
  defp mutate(party_id, reply_fun), do: mutate(party_id, owner(party_id), reply_fun)

  defp mutate(_party_id, {:error, _reason} = error, _reply_fun), do: error

  defp mutate(party_id, {:ok, owner}, reply_fun) do
    case Entry.get_and_update(owner, &with_previous(party_id, &1, reply_fun)) do
      {{:ok, state} = ok, previous} ->
        notify(previous, {:party_updated, state})
        ok

      {other, _previous} ->
        other
    end
  catch
    :exit, _ -> {:error, :not_found}
  end

  defp with_previous(party_id, %State{party_id: party_id} = state, reply_fun) do
    {reply, new_state} = reply_fun.(state)
    {{reply, state}, new_state}
  end

  defp with_previous(_party_id, other, _reply_fun), do: {{{:error, :not_found}, other}, other}

  @spec characters_query(non_neg_integer()) :: Ecto.Query.t()
  defp characters_query(party_id) do
    from c in Character, where: c.party_id == ^party_id
  end

  @spec build_state(Party.t(), [Member.t()]) :: State.t()
  defp build_state(%Party{} = party, members) do
    %State{
      party_id: party.id,
      name: party.name,
      leader_char_id: party.leader_char_id,
      exp_share: party.exp_share,
      item_pickup_share: party.item_pickup_share,
      members: Map.new(members, &{&1.char_id, &1})
    }
  end

  @spec map_party_error(Changeset.t()) :: {:error, :name_taken | :invalid_name | Changeset.t()}
  defp map_party_error(changeset) do
    case changeset.errors[:name] do
      {_msg, opts} ->
        if Keyword.get(opts, :constraint) == :unique do
          {:error, :name_taken}
        else
          {:error, :invalid_name}
        end

      nil ->
        {:error, changeset}
    end
  end

  defp start_entry(opts, attempts \\ 5) do
    case DynamicSupervisor.start_child(Cluster.owner_supervisor(), {Entry, opts}) do
      {:ok, _pid} ->
        :ok

      :ignore when attempts > 0 ->
        Process.sleep(50)
        start_entry(opts, attempts - 1)

      :ignore ->
        {:error, :already_registered}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp stop_entry(pid) do
    GenServer.stop(pid, :normal, 1_000)
  catch
    :exit, _ -> :ok
  end

  @spec notify(State.t(), event()) :: :ok
  defp notify(state, event), do: send_each(state, {:social, event})

  defp send_each(%State{members: members}, message) do
    Enum.each(members, fn {char_id, _member} -> PlayerEvents.notify(char_id, message) end)
  end
end
