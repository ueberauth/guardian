defmodule Guardian.Plug.RefreshFromCookieClaimsTest do
  @moduledoc false

  use ExUnit.Case, async: true

  import Plug.Conn
  import Plug.Test

  alias Guardian.Plug.{Pipeline, VerifyHeader, VerifySession}

  defmodule Handler do
    @moduledoc false
    @behaviour Guardian.Plug.ErrorHandler

    @impl Guardian.Plug.ErrorHandler
    def auth_error(conn, {type, reason}, _opts), do: Plug.Conn.send_resp(conn, 401, inspect({type, reason}))
  end

  defmodule Impl do
    @moduledoc false
    use Guardian, otp_app: :guardian, issuer: "MyApp", secret_key: "shared-secret"

    def subject_for_token(%{id: id}, _claims), do: {:ok, id}
    def resource_from_claims(%{"sub" => id}), do: {:ok, %{id: id}}

    def on_exchange(old, new, _opts) do
      send(self(), :exchanged)
      {:ok, old, new}
    end
  end

  defmodule OtherIssuer do
    @moduledoc false
    use Guardian, otp_app: :guardian, issuer: "Other", secret_key: "shared-secret"

    def subject_for_token(%{id: id}, _claims), do: {:ok, id}
    def resource_from_claims(%{"sub" => id}), do: {:ok, %{id: id}}
  end

  defp refresh_token(claims, impl \\ Impl) do
    {:ok, token, _} = impl.encode_and_sign(%{id: "jane"}, claims, token_type: "refresh")
    token
  end

  defp call(plug, cookie, opts, session \\ %{}, headers \\ []) do
    conn = conn(:get, "/")

    %{conn | req_headers: headers}
    |> init_test_session(session)
    |> put_req_cookie("guardian_default_token", cookie)
    |> Pipeline.put_module(Impl)
    |> Pipeline.put_error_handler(Handler)
    |> plug.call(plug.init(opts))
  end

  defp assert_rejected(conn, reason) do
    assert conn.halted
    assert {401, _, body} = sent_resp(conn)
    assert body == inspect({:invalid_token, reason})
    assert_not_authenticated(conn)
  end

  defp assert_not_authenticated(conn) do
    refute Guardian.Plug.current_token(conn)
    refute Guardian.Plug.current_claims(conn)
    refute get_session(conn, "guardian_default_token")
    refute_received :exchanged
  end

  for plug <- [VerifyHeader, VerifySession] do
    describe "#{inspect(plug)} falling back to the cookie" do
      @plug plug

      test "rejects a cookie that does not satisfy :claims" do
        cookie = refresh_token(%{"aud" => "user"})

        for refresh <- [true, [], [claims: %{"aud" => "user"}]] do
          @plug
          |> call(cookie, claims: %{aud: "admin"}, refresh_from_cookie: refresh)
          |> assert_rejected("aud")
        end
      end

      test "rejects when both the primary token and the cookie fail :claims" do
        {:ok, token, _} = Impl.encode_and_sign(%{id: "jane"}, %{"aud" => "user"})
        cookie = refresh_token(%{"aud" => "user"})
        opts = [claims: %{"aud" => "admin"}, refresh_from_cookie: true]

        conn =
          case @plug do
            VerifyHeader -> call(@plug, cookie, opts, %{}, [{"authorization", "Bearer " <> token}])
            VerifySession -> call(@plug, cookie, opts, %{guardian_default_token: token})
          end

        assert conn.halted
        assert {401, _, ~s({:invalid_token, "aud"})} = sent_resp(conn)
        refute Guardian.Plug.current_token(conn)
        refute_received :exchanged
      end

      test "rejects a cookie from another issuer before the exchange replaces it" do
        @plug
        |> call(refresh_token(%{}, OtherIssuer), claims: %{"iss" => "MyApp"}, refresh_from_cookie: true)
        |> assert_rejected("iss")
      end

      test "accepts a cookie that satisfies :claims, comparing typ with the exchanged type" do
        conn =
          call(@plug, refresh_token(%{"aud" => ["admin", "user"]}),
            claims: %{"typ" => "access", "aud" => "admin"},
            refresh_from_cookie: true
          )

        refute conn.halted
        assert %{"typ" => "access", "aud" => ["admin", "user"]} = Guardian.Plug.current_claims(conn)
      end

      test "rejects when the exchanged type does not satisfy the typ claim" do
        @plug
        |> call(refresh_token(%{}), claims: %{"typ" => "access"}, refresh_from_cookie: [exchange_to: "other"])
        |> assert_rejected("typ")
      end

      test "checks :claims given in the refresh options, except typ" do
        cookie = refresh_token(%{"aud" => "user"})

        @plug
        |> call(cookie, refresh_from_cookie: [claims: %{"aud" => "admin"}])
        |> assert_rejected("aud")

        conn = call(@plug, cookie, refresh_from_cookie: [claims: %{"aud" => "user", "typ" => "access"}])
        assert %{"typ" => "access"} = Guardian.Plug.current_claims(conn)
      end

      test "applies :max_age to the cookie" do
        cookie = refresh_token(%{"auth_time" => Guardian.timestamp() - 7200})

        @plug
        |> call(cookie, max_age: {1, :hour}, refresh_from_cookie: true)
        |> assert_not_authenticated()

        conn = call(@plug, cookie, max_age: {3, :hours}, refresh_from_cookie: true)
        assert Guardian.Plug.current_token(conn)
      end

      test "lets the refresh options override :max_age" do
        cookie = refresh_token(%{"auth_time" => Guardian.timestamp() - 7200})
        conn = call(@plug, cookie, max_age: {1, :hour}, refresh_from_cookie: [max_age: {3, :hours}])
        assert Guardian.Plug.current_token(conn)
      end
    end
  end

  describe "claims given at both levels" do
    defmodule Levels do
      @moduledoc false
      use Guardian, otp_app: :guardian, issuer: "MyApp", secret_key: "secret"

      def subject_for_token(%{id: id}, _claims), do: {:ok, id}
      def resource_from_claims(%{"sub" => id}), do: {:ok, %{id: id}}
    end

    defmodule LevelsHandler do
      @moduledoc false
      def auth_error(conn, reason, _opts), do: Plug.Conn.send_resp(conn, 401, inspect(reason))
    end

    defp with_cookie(claims, opts) do
      {:ok, token, _} = Levels.encode_and_sign(%{id: "jane"}, claims, token_type: "refresh")

      :get
      |> conn("/")
      |> put_req_cookie("guardian_default_token", token)
      |> Pipeline.call(module: Levels, error_handler: LevelsHandler)
      |> VerifyHeader.call(VerifyHeader.init(opts))
    end

    test "must all be satisfied" do
      opts = [claims: %{"aud" => "web"}, refresh_from_cookie: [claims: %{"aud" => "remember"}]]

      assert with_cookie(%{"aud" => "web"}, opts).halted
      assert with_cookie(%{"aud" => "remember"}, opts).halted
      assert Guardian.Plug.authenticated?(with_cookie(%{"aud" => ["web", "remember"]}, opts))
    end

    test "an expired cookie is ignored whatever its claims" do
      conn =
        with_cookie(%{"exp" => Guardian.timestamp() - 10}, claims: %{"role" => "member"}, refresh_from_cookie: true)

      refute conn.halted
      refute Guardian.Plug.authenticated?(conn)
    end
  end
end
