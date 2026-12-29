defmodule Guardian.Plug.SignOutTest do
  @moduledoc false

  use ExUnit.Case, async: true

  import Plug.Conn
  import Plug.Test

  alias Guardian.Plug.{Pipeline, VerifySession}

  defmodule Impl do
    @moduledoc false
    use Guardian, otp_app: :guardian, issuer: "MyApp", secret_key: "secret"

    def subject_for_token(%{id: id}, _claims), do: {:ok, id}
    def resource_from_claims(%{"sub" => id}), do: {:ok, %{id: id}}

    def before_sign_out(conn, _key, opts), do: if(opts[:refuse], do: {:error, :refused}, else: {:ok, conn})
    def on_revoke(claims, _token, opts), do: if(opts[:fail_revoke], do: {:error, :unavailable}, else: {:ok, claims})
  end

  defmodule Handler do
    @moduledoc false
    def auth_error(conn, {type, reason}, _opts), do: Plug.Conn.send_resp(conn, 401, inspect({type, reason}))
  end

  def tenant_secret(_conn), do: "tenant-secret"

  setup do
    {:ok, token, _} = Impl.encode_and_sign(%{id: "jane"}, %{}, secret: "tenant-secret")

    conn =
      :get
      |> conn("/")
      |> init_test_session(%{"guardian_default_token" => token, "guardian_admin_token" => token, "locale" => "en"})
      |> Pipeline.put_module(Impl)
      |> Pipeline.put_error_handler(Handler)
      |> VerifySession.call(secret: &__MODULE__.tenant_secret/1)

    assert Guardian.Plug.authenticated?(conn)
    {:ok, conn: conn}
  end

  test "removes every token from the session, loaded or not", %{conn: conn} do
    conn = Impl.Plug.sign_out(conn, secret: "tenant-secret")

    refute conn.halted
    refute Guardian.Plug.authenticated?(conn)
    assert get_session(conn) == %{"locale" => "en"}
  end

  test "resolves a secret that depends on the connection", %{conn: conn} do
    conn = Impl.Plug.sign_out(conn, secret: &__MODULE__.tenant_secret/1)

    refute conn.halted
    assert get_session(conn) == %{"locale" => "en"}
  end

  test "with a key leaves other tokens alone", %{conn: conn} do
    conn = Impl.Plug.sign_out(conn, key: :default, secret: "tenant-secret")
    assert conn |> get_session() |> Map.keys() == ["guardian_admin_token", "locale"]
  end

  test "signs out locally and reports the error when the token cannot be revoked", %{conn: conn} do
    for opts <- [[], [key: :default], [secret: "tenant-secret", fail_revoke: true, clear_remember_me: true]] do
      conn = Impl.Plug.sign_out(conn, opts)

      assert conn.halted
      assert conn.status == 401
      refute Guardian.Plug.authenticated?(conn)
      refute get_session(conn, "guardian_default_token")
      assert Map.has_key?(conn.resp_cookies, "guardian_default_token") == !!opts[:clear_remember_me]
    end
  end

  test "stays signed in when before_sign_out returns an error", %{conn: conn} do
    conn = Impl.Plug.sign_out(conn, refuse: true)

    assert conn.halted
    assert Guardian.Plug.authenticated?(conn)
    assert get_session(conn, "guardian_default_token")
  end

  test "clears the remember_me cookie when signing out of :all", %{conn: conn} do
    conn = Impl.Plug.sign_out(conn, key: :all, secret: "tenant-secret", clear_remember_me: true)
    assert Map.keys(conn.resp_cookies) == ["guardian_default_token"]
  end
end
