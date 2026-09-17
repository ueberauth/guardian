defmodule Guardian.Plug.EnsureAuthenticatedTest do
  @moduledoc false

  import Plug.Test
  import Plug.Conn
  use ExUnit.Case, async: true

  alias Guardian.Plug.EnsureAuthenticated

  defmodule Handler do
    @moduledoc false

    import Plug.Conn
    @behaviour Guardian.Plug.ErrorHandler

    @impl Guardian.Plug.ErrorHandler
    def auth_error(conn, {type, reason}, _opts) do
      body = inspect({type, reason})
      send_resp(conn, 401, body)
    end
  end

  defmodule Impl do
    @moduledoc false

    use Guardian,
      otp_app: :guardian,
      token_module: Guardian.Support.TokenModule

    def subject_for_token(%{id: id}, _claims), do: {:ok, id}
    def subject_for_token(%{"id" => id}, _claims), do: {:ok, id}

    def resource_from_claims(%{"sub" => id}), do: {:ok, %{id: id}}
  end

  @resource %{id: "bobby"}

  setup do
    impl = Impl
    handler = Handler
    {:ok, token, claims} = Impl.encode_and_sign(@resource, %{custom: true})
    {:ok, %{claims: claims, conn: conn(:get, "/"), token: token, impl: impl, handler: handler}}
  end

  describe "with no authenticated token" do
    test "returns an error", ctx do
      conn = EnsureAuthenticated.call(ctx.conn, module: ctx.impl, error_handler: ctx.handler)
      assert {401, _, "{:unauthenticated, :unauthenticated}"} = sent_resp(conn)
      assert conn.halted
    end

    test "does not halt conn when option is set to false", ctx do
      conn = EnsureAuthenticated.call(ctx.conn, module: ctx.impl, error_handler: ctx.handler, halt: false)
      assert {401, _, "{:unauthenticated, :unauthenticated}"} = sent_resp(conn)
      refute conn.halted
    end
  end

  describe "with an authenticated token" do
    setup ctx do
      conn =
        ctx.conn
        |> Guardian.Plug.put_current_token(ctx.token, [])
        |> Guardian.Plug.put_current_claims(ctx.claims, [])

      {:ok, %{conn: conn}}
    end

    test "allows the plug to continue", ctx do
      conn = EnsureAuthenticated.call(ctx.conn, module: ctx.impl, error_handler: ctx.handler)
      refute conn.halted
      refute conn.status == 401
    end

    test "rejects when claims to not match", ctx do
      conn =
        EnsureAuthenticated.call(
          ctx.conn,
          module: ctx.impl,
          error_handler: ctx.handler,
          claims: %{no: "access"}
        )

      assert conn.halted
      assert conn.status == 401
      assert {401, _, "{:unauthenticated, \"no\"}"} = sent_resp(conn)
    end

    test "allows the plug to continue if the claims do match, with atom keys", ctx do
      conn =
        EnsureAuthenticated.call(
          ctx.conn,
          module: ctx.impl,
          error_handler: ctx.handler,
          claims: %{custom: true}
        )

      refute conn.halted
      refute conn.status == 401
    end

    test "allows the plug to continue if the claims do match, with string keys", ctx do
      conn =
        EnsureAuthenticated.call(
          ctx.conn,
          module: ctx.impl,
          error_handler: ctx.handler,
          claims: %{"custom" => true}
        )

      refute conn.halted
      refute conn.status == 401
    end

    test "does not hand the claims to the token module when max_age is not given", ctx do
      conn =
        EnsureAuthenticated.call(
          ctx.conn,
          module: ctx.impl,
          error_handler: ctx.handler,
          fail_verify_claims: :token_expired
        )

      refute conn.halted
      refute conn.status == 401
    end

    test "rejects when the token module rejects the claims and max_age is given", ctx do
      conn =
        EnsureAuthenticated.call(
          ctx.conn,
          module: ctx.impl,
          error_handler: ctx.handler,
          max_age: {1, :hour},
          fail_verify_claims: :token_expired
        )

      assert conn.halted
      assert {401, _, "{:unauthenticated, :token_expired}"} = sent_resp(conn)
    end
  end

  describe "with the max_age option" do
    defmodule JwtImpl do
      @moduledoc false

      use Guardian,
        otp_app: :guardian,
        token_module: Guardian.Token.Jwt,
        issuer: "EnsureAuthenticatedTest",
        secret_key: "ensure-authenticated-test-secret",
        allowed_algos: ["HS512"]

      def subject_for_token(%{id: id}, _claims), do: {:ok, id}
      def resource_from_claims(%{"sub" => id}), do: {:ok, %{id: id}}
    end

    setup ctx do
      auth_time = Guardian.timestamp() - 10_000
      {:ok, token, claims} = JwtImpl.encode_and_sign(@resource, %{"auth_time" => auth_time})

      conn =
        ctx.conn
        |> Guardian.Plug.put_current_token(token, [])
        |> Guardian.Plug.put_current_claims(claims, [])

      {:ok, %{conn: conn, claims: claims, token: token}}
    end

    test "the aged token verifies without max_age", ctx do
      assert {:ok, %{"auth_time" => auth_time}} = JwtImpl.decode_and_verify(ctx.token)
      assert auth_time == ctx.claims["auth_time"]
    end

    test "rejects a token whose auth_time is older than max_age", ctx do
      conn =
        EnsureAuthenticated.call(
          ctx.conn,
          module: JwtImpl,
          error_handler: ctx.handler,
          max_age: {1, :hour}
        )

      assert conn.halted
      assert {401, _, "{:unauthenticated, :token_expired}"} = sent_resp(conn)
    end

    test "allows a token whose auth_time is within max_age", ctx do
      conn =
        EnsureAuthenticated.call(
          ctx.conn,
          module: JwtImpl,
          error_handler: ctx.handler,
          max_age: {1, :week}
        )

      refute conn.halted
      refute conn.status == 401
    end

    test "allows the aged token when max_age is not given", ctx do
      conn = EnsureAuthenticated.call(ctx.conn, module: JwtImpl, error_handler: ctx.handler)

      refute conn.halted
      refute conn.status == 401
    end
  end
end
