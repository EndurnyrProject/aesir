defmodule Aesir.Commons.Auth do
  @moduledoc """
  Authentication context for user login and account management.
  """

  import Ecto.Query, only: [from: 2]

  alias Aesir.Commons.Models.Account
  alias Aesir.Commons.Models.Character
  alias Aesir.Repo

  @doc """
  Authenticates a user with userid and password.

  Returns {:ok, account} on successful authentication or 
  {:error, reason} on failure.
  """
  def authenticate_user(userid, password) when is_binary(userid) and is_binary(password) do
    case get_account_by_userid(userid) do
      nil ->
        Bcrypt.no_user_verify()
        {:error, :invalid_credentials}

      account ->
        if verify_password(password, account.user_pass) and account_active?(account) do
          {:ok, update_login_info(account)}
        else
          {:error, :invalid_credentials}
        end
    end
  end

  @doc """
  Gets an account by userid.
  """
  def get_account_by_userid(userid) do
    Repo.get_by(Account, userid: userid)
  end

  @type restriction_result :: %{
          character_id: integer(),
          account_id: integer(),
          state: integer(),
          outcome: :changed | :unchanged,
          unban_time: NaiveDateTime.t() | nil
        }

  @doc "Resolves a character and authorizes the change against its locked account."
  @spec restrict_account(
          String.t(),
          {:ban, pos_integer()} | :unban | :block | :unblock,
          NaiveDateTime.t(),
          (integer() -> :ok | {:error, atom()})
        ) ::
          {:ok, restriction_result()} | {:error, {atom(), {integer(), integer()} | nil}}
  def restrict_account(name, operation, now, authorize) do
    Repo.transact(fn ->
      query =
        from c in Character,
          join: a in Account,
          on: a.id == c.account_id,
          where: c.name == ^name,
          select: {c.id, a},
          limit: 2,
          lock: "FOR UPDATE"

      case Repo.all(query) do
        [{id, account}] -> restrict(id, account, operation, now, authorize)
        [] -> {:error, {:not_found, nil}}
        _ -> {:error, {:ambiguous, nil}}
      end
    end)
  rescue
    Postgrex.Error -> {:error, {:persistence_failed, nil}}
    DBConnection.ConnectionError -> {:error, {:unconfirmed, nil}}
  end

  defp restrict(id, account, operation, now, authorize) do
    with :ok <- authorize.(account.group_id),
         {:ok, attrs} <- restriction(operation, account, now),
         changeset = Ecto.Changeset.change(account, attrs),
         {:ok, saved} <- Repo.update(changeset) do
      outcome = if map_size(changeset.changes) == 0, do: :unchanged, else: :changed

      {:ok,
       %{
         character_id: id,
         account_id: saved.id,
         outcome: outcome,
         state: saved.state,
         unban_time: saved.unban_time
       }}
    else
      {:error, reason} when is_atom(reason) -> {:error, {reason, {id, account.id}}}
      {:error, _} -> {:error, {:persistence_failed, {id, account.id}}}
    end
  end

  defp restriction(:block, %{state: state}, _) when state in [0, 5], do: {:ok, [state: 5]}
  defp restriction(:unblock, %{state: state}, _) when state in [0, 5], do: {:ok, [state: 0]}
  defp restriction(:unban, _, _), do: {:ok, [unban_time: nil]}

  defp restriction({:ban, n}, %{unban_time: prior}, now) when n in 1..2_147_483_647 do
    base = if prior && NaiveDateTime.after?(prior, now), do: prior, else: now

    if NaiveDateTime.diff(~N[9999-12-31 23:59:59], base) >= n do
      {:ok, [unban_time: NaiveDateTime.add(NaiveDateTime.truncate(base, :second), n, :second)]}
    else
      {:error, :invalid_duration}
    end
  end

  defp restriction({:ban, _}, _, _), do: {:error, :invalid_duration}
  defp restriction(_, _, _), do: {:error, :conflicting_state}

  @doc "Changes only the account's membership to a group validated by the operator task."
  @spec assign_group(Account.t(), non_neg_integer()) ::
          {:ok, Account.t()} | {:error, Ecto.Changeset.t()}
  def assign_group(%Account{} = account, id) when is_integer(id) and id >= 0 do
    account
    |> Ecto.Changeset.change(group_id: id)
    |> Repo.update(stale_error_field: :group_id)
  end

  @doc """
  Gets an account by id.
  """
  def get_account!(id), do: Repo.get!(Account, id)

  @doc "Looks up the current account, returning nil if it no longer exists."
  @spec get_account(integer()) :: Account.t() | nil
  def get_account(id), do: Repo.get(Account, id)

  @doc """
  Lists the name, class, base level and last login of an account's characters in
  slot order.

  The login server sends these with the char-server list so the client can show
  them before a char server is chosen.
  """
  @spec list_character_summaries(integer()) :: [
          %{
            name: String.t(),
            class: integer(),
            base_level: integer(),
            last_login: NaiveDateTime.t() | nil
          }
        ]
  def list_character_summaries(account_id) do
    Repo.all(
      from c in Character,
        where: c.account_id == ^account_id,
        order_by: c.char_num,
        select: %{
          name: c.name,
          class: c.class,
          base_level: c.base_level,
          last_login: c.last_login
        }
    )
  end

  @doc """
  Creates a new account.
  """
  def create_account(attrs \\ %{}) do
    attrs =
      Map.put(attrs, :user_pass, hash_password(attrs[:user_pass] || attrs["user_pass"]))

    %Account{}
    |> Account.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Hashes a password using bcrypt.
  """
  def hash_password(password) when is_binary(password) do
    Bcrypt.hash_pwd_salt(password)
  end

  @doc """
  Verifies a password against a hash.
  """
  def verify_password(password, hash) when is_binary(password) and is_binary(hash) do
    Bcrypt.verify_pass(password, hash)
  end

  @doc """
  Checks if an account is active (not banned or expired).
  """
  def account_active?(%Account{} = account) do
    now = NaiveDateTime.utc_now()

    cond do
      account.state != 0 ->
        false

      account.unban_time && NaiveDateTime.compare(now, account.unban_time) == :lt ->
        false

      account.expiration_time && NaiveDateTime.compare(now, account.expiration_time) == :gt ->
        false

      true ->
        true
    end
  end

  @doc """
  Updates login information for an account.
  """
  def update_login_info(%Account{} = account) do
    now = NaiveDateTime.utc_now()

    {:ok, updated_account} =
      account
      |> Account.changeset(%{
        logincount: account.logincount + 1,
        lastlogin: now
      })
      |> Repo.update()

    updated_account
  end
end
