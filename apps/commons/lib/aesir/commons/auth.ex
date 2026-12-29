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
      account.state == 5 ->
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
