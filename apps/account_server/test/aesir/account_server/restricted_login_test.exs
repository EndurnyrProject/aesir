defmodule Aesir.AccountServer.RestrictedLoginTest do
  use Aesir.DataCase, async: true
  import Aesir.Factory
  alias Aesir.AccountServer
  alias Aesir.Commons.Auth
  alias Aesir.Net.LoginRequest

  test "restrictions fail like invalid credentials without updating login history" do
    password = Auth.hash_password("password")

    for attrs <- [
          [state: 1],
          [state: 2],
          [state: 5],
          [state: 9],
          [unban_time: ~N[2100-01-01 00:00:00]],
          [expiration_time: ~N[2000-01-01 00:00:00]]
        ] do
      a = insert(:account, [user_pass: password] ++ attrs)
      request = %LoginRequest{username: a.userid, password: "password"}

      assert {:ok, _, [login_failed: %{reason_code: 1}]} =
               AccountServer.handle_message(request, :control, %{})

      assert Auth.get_account!(a.id).logincount == 0
    end

    assert Auth.account_active?(build(:account, unban_time: ~N[2000-01-01 00:00:00]))
  end
end
