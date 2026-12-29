# Plug

Guardian's plugs find a token in a request, verify it, and load the resource it belongs to. They are compiled only when [Plug](https://hexdocs.pm/plug) is a dependency of your application.

This guide authenticates a JSON API with the `Authorization` header. For browser sessions, see the [tutorial](tutorial-start.html). You'll need an [implementation module](introduction-implementation.html) first, called `MyApp.Guardian` here.

## The plugs

| Plug | What it does |
| --- | --- |
| `Guardian.Plug.Pipeline` | Sets the implementation module and error handler for the plugs after it |
| `Guardian.Plug.VerifyHeader` | Verifies a token from the `Authorization` header |
| `Guardian.Plug.VerifySession` | Verifies a token from the session |
| `Guardian.Plug.EnsureAuthenticated` | Stops the request if no valid token was found |
| `Guardian.Plug.EnsureNotAuthenticated` | Stops the request if a valid token was found |
| `Guardian.Plug.LoadResource` | Loads the resource the token belongs to |
| `Guardian.Plug.SlidingCookie` | Replaces a token in a cookie before it expires |
| `Guardian.Permissions` | Checks the token's [permissions](permissions-start.html) |

The verify plugs do nothing when there is no token, so requests without one continue. Add `EnsureAuthenticated` wherever a token is required.

## Create a pipeline

```elixir
# lib/my_app/auth_pipeline.ex

defmodule MyApp.AuthPipeline do
  use Guardian.Plug.Pipeline,
    otp_app: :my_app,
    module: MyApp.Guardian,
    error_handler: MyApp.AuthErrorHandler

  plug Guardian.Plug.VerifyHeader, claims: %{"typ" => "access"}
  plug Guardian.Plug.EnsureAuthenticated
  plug Guardian.Plug.LoadResource
end
```

`claims: %{"typ" => "access"}` rejects other types of token, such as refresh tokens. Set `verify_token_type: true` in your implementation module's configuration to make that the default.

## Handle errors

When a plug rejects a request, it calls the error handler and then halts the connection:

```elixir
# lib/my_app/auth_error_handler.ex

defmodule MyApp.AuthErrorHandler do
  import Plug.Conn

  @behaviour Guardian.Plug.ErrorHandler

  @impl Guardian.Plug.ErrorHandler
  def auth_error(conn, {type, _reason}, _opts) do
    status = if type == :unauthorized, do: 403, else: 401

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(%{error: to_string(type)}))
  end
end
```

| Type | Meaning |
| --- | --- |
| `:invalid_token` | A token was found, but it is expired, badly signed or has the wrong claims |
| `:unauthenticated` | No valid token was found where one is required |
| `:already_authenticated` | `EnsureNotAuthenticated` found a valid token |
| `:no_resource_found` | The token is valid, but its resource could not be loaded |
| `:unauthorized` | The token doesn't have the required permissions |

The reason has more detail. It is useful in logs, but best kept out of responses.

## Issue and use tokens

This router issues a short-lived access token and a longer-lived refresh token. The client sends the access token with each request, and trades the refresh token for a new access token when that expires.

```elixir
# lib/my_app/router.ex

defmodule MyApp.Router do
  use Plug.Router

  plug :match
  plug Plug.Parsers, parsers: [:json], json_decoder: Jason
  plug :dispatch

  post "/login" do
    with %{"username" => username, "password" => password} <- conn.body_params,
         {:ok, user} <- MyApp.Accounts.authenticate_user(username, password),
         {:ok, access, _claims} <- MyApp.Guardian.encode_and_sign(user, %{}, ttl: {15, :minutes}),
         {:ok, refresh, _claims} <-
           MyApp.Guardian.encode_and_sign(user, %{}, token_type: "refresh", ttl: {30, :days}) do
      json(conn, 200, %{access_token: access, refresh_token: refresh})
    else
      _ -> json(conn, 401, %{error: "invalid_credentials"})
    end
  end

  post "/refresh" do
    with %{"refresh_token" => refresh} <- conn.body_params,
         {:ok, _old, {access, _claims}} <-
           MyApp.Guardian.exchange(refresh, "refresh", "access", ttl: {15, :minutes}) do
      json(conn, 200, %{access_token: access})
    else
      _ -> json(conn, 401, %{error: "invalid_token"})
    end
  end

  forward "/api", to: MyApp.ApiRouter

  match _ do
    json(conn, 404, %{error: "not_found"})
  end

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end
end
```

Everything under `/api` goes through the pipeline:

```elixir
# lib/my_app/api_router.ex

defmodule MyApp.ApiRouter do
  use Plug.Router

  plug MyApp.AuthPipeline
  plug :match
  plug :dispatch

  get "/me" do
    user = MyApp.Guardian.Plug.current_resource(conn)

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(200, Jason.encode!(%{username: user.username}))
  end

  match _ do
    send_resp(conn, 404, "")
  end
end
```

```sh
$ curl localhost:4000/api/me -H "Authorization: Bearer $ACCESS_TOKEN"
```

`MyApp.Guardian.Plug` is generated by `use Guardian`. As well as `current_resource/1` it has `current_token/1`, `current_claims/1`, `authenticated?/1`, `sign_in/2`, `sign_out/1` and `remember_me/2`.

## Remember a browser

`remember_me/2` puts a refresh token in a cookie, so a browser can stay signed in after its session ends:

```elixir
conn
|> MyApp.Guardian.Plug.sign_in(user)
|> MyApp.Guardian.Plug.remember_me(user)
```

Give the verify plug `refresh_from_cookie: true` to use the cookie when there is no token in the session:

```elixir
plug Guardian.Plug.VerifySession, claims: %{"typ" => "access"}, refresh_from_cookie: true
```

Set the cookie's attributes in your implementation module's configuration, and clear it when signing out:

```elixir
config :my_app, MyApp.Guardian, cookie_options: [secure: true, http_only: true, same_site: "Lax"]
```

```elixir
MyApp.Guardian.Plug.sign_out(conn, clear_remember_me: true)
```

## Learn more

* [Pipelines](plug-pipelines.html): combining pipelines and changing the error handler
* [Runtime secrets](plug-runtime-secrets.html): choosing the secret for each request
