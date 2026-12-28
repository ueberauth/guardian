defmodule Guardian.Plug.VerifyTokenTypeTest do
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

  defmodule Strict do
    @moduledoc false
    use Guardian, otp_app: :guardian, issuer: "MyApp", secret_key: "secret", verify_token_type: true

    def subject_for_token(%{id: id}, _claims), do: {:ok, id}
    def resource_from_claims(%{"sub" => id}), do: {:ok, %{id: id}}
  end

  defmodule Lenient do
    @moduledoc false
    use Guardian, otp_app: :guardian, issuer: "MyApp", secret_key: "secret"

    def subject_for_token(%{id: id}, _claims), do: {:ok, id}
    def resource_from_claims(%{"sub" => id}), do: {:ok, %{id: id}}
  end

  defp call(plug, impl, type, opts \\ []) do
    {:ok, token, _} = impl.encode_and_sign(%{id: "jane"}, %{}, token_type: type)
    conn = :get |> conn("/") |> Pipeline.put_module(impl) |> Pipeline.put_error_handler(Handler)

    conn =
      case plug do
        VerifyHeader -> put_req_header(conn, "authorization", "Bearer " <> token)
        VerifySession -> init_test_session(conn, %{guardian_default_token: token})
      end

    plug.call(conn, plug.init(opts))
  end

  for plug <- [VerifyHeader, VerifySession] do
    describe "#{inspect(plug)}" do
      @plug plug

      test "with verify_token_type only accepts the default type" do
        refute call(@plug, Strict, "access").halted

        for type <- ["refresh", "password_reset"] do
          conn = call(@plug, Strict, type)
          assert conn.halted
          assert {401, _, ~s({:invalid_token, "typ"})} = sent_resp(conn)
        end
      end

      test "with verify_token_type an explicit typ wins, with string or atom keys" do
        for claims <- [%{typ: "refresh"}, %{"typ" => "refresh"}] do
          refute call(@plug, Strict, "refresh", claims: claims).halted
          assert call(@plug, Strict, "access", claims: claims).halted
        end
      end

      test "with verify_token_type still refreshes from a cookie" do
        {:ok, cookie, _} = Strict.encode_and_sign(%{id: "jane"}, %{}, token_type: "refresh")

        conn =
          :get
          |> conn("/")
          |> init_test_session(%{})
          |> put_req_cookie("guardian_default_token", cookie)
          |> Pipeline.put_module(Strict)
          |> Pipeline.put_error_handler(Handler)
          |> @plug.call(@plug.init(refresh_from_cookie: true))

        refute conn.halted
        assert %{"typ" => "access"} = Guardian.Plug.current_claims(conn)
      end

      test "without verify_token_type accepts any type" do
        refute call(@plug, Lenient, "refresh").halted
      end
    end
  end
end
