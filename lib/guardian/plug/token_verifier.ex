if Code.ensure_loaded?(Plug) do
  defmodule Guardian.Plug.TokenVerifier do
    @moduledoc false
    # What `Guardian.Plug.VerifyHeader` and `Guardian.Plug.VerifySession` do once each has said where
    # to find its token.

    alias Guardian.Plug.Pipeline

    @type fetch_token :: (Plug.Conn.t(), Keyword.t() -> {:ok, Guardian.Token.token()} | :no_token_found)

    @spec call(Plug.Conn.t(), Keyword.t(), fetch_token) :: Plug.Conn.t()
    def call(conn, opts, fetch_token) do
      with nil <- Guardian.Plug.current_token(conn, opts),
           {:ok, token} <- fetch_token.(conn, opts),
           {:ok, claims} <- verify(conn, token, opts) do
        key = Pipeline.fetch_key(conn, opts)

        conn
        |> Guardian.Plug.put_current_token(token, key: key)
        |> Guardian.Plug.put_current_claims(claims, key: key)
      else
        result -> not_verified(conn, result, opts)
      end
    end

    defp verify(conn, token, opts) do
      module = Pipeline.fetch_module!(conn, opts)
      claims_to_check = Guardian.Plug.claims_to_check(module, opts)

      Guardian.decode_and_verify(module, token, claims_to_check, Guardian.Plug.resolve_secret(conn, opts))
    end

    defp not_verified(conn, result, opts) do
      case Keyword.get(opts, :refresh_from_cookie) do
        true -> Guardian.Plug.VerifyCookie.refresh_from_cookie(conn, [], opts)
        cookie_opts when is_list(cookie_opts) -> Guardian.Plug.VerifyCookie.refresh_from_cookie(conn, cookie_opts, opts)
        _ -> handle_result(conn, result, opts)
      end
    end

    defp handle_result(conn, {:error, reason}, opts) do
      handler = Pipeline.fetch_error_handler!(conn, opts)

      conn
      |> handler.auth_error({:invalid_token, reason}, opts)
      |> Guardian.Plug.maybe_halt(opts)
    end

    # There was no token, or an earlier plug has already verified one.
    defp handle_result(conn, _result, _opts), do: conn
  end
end
