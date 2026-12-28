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

  defmodule CustomVerify do
    @moduledoc false
    use Guardian.Token.Verify

    def verify_claim(_mod, "auth_time", _claims, _opts), do: {:error, :custom_verify}
    def verify_claim(_mod, _key, claims, _opts), do: {:ok, claims}
  end

  defmodule CustomVerifyImpl do
    @moduledoc false
    use Guardian, otp_app: :guardian, token_module: Guardian.Support.TokenModule, token_verify_module: CustomVerify

    def subject_for_token(%{id: id}, _claims), do: {:ok, id}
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

    test "rejects when auth_time is older than max_age", ctx do
      conn = call_with_auth_time(ctx, Guardian.timestamp() - 7200, max_age: {1, :hour})

      assert conn.halted
      assert {401, _, "{:unauthenticated, :token_expired}"} = sent_resp(conn)
    end

    test "rejects a non-numeric auth_time when max_age is given", ctx do
      conn = call_with_auth_time(ctx, "now", max_age: {1, :hour})

      assert conn.halted
      assert {401, _, "{:unauthenticated, :invalid_token}"} = sent_resp(conn)
    end

    test "checks max_age with the configured token_verify_module", ctx do
      conn = call_with_auth_time(%{ctx | impl: CustomVerifyImpl}, Guardian.timestamp(), max_age: {1, :hour})
      assert {401, _, "{:unauthenticated, :custom_verify}"} = sent_resp(conn)
    end

    test "allows an auth_time within max_age", ctx do
      refute call_with_auth_time(ctx, Guardian.timestamp() - 7200, max_age: {3, :hours}).halted
    end

    test "ignores auth_time without max_age, and max_age without auth_time", ctx do
      refute call_with_auth_time(ctx, Guardian.timestamp() - 7200, []).halted
      refute call_with_auth_time(ctx, nil, max_age: {1, :hour}).halted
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
  end

  defp call_with_auth_time(ctx, auth_time, opts) do
    ctx.conn
    |> Guardian.Plug.put_current_claims(Map.put(ctx.claims, "auth_time", auth_time), [])
    |> EnsureAuthenticated.call([module: ctx.impl, error_handler: ctx.handler] ++ opts)
  end
end
