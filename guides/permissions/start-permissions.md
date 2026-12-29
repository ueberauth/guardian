# Permissions

`Guardian.Permissions` stores permissions in a token and checks them later. They work like OAuth scopes: a broad grant that lasts as long as the token.

Changing a user's permissions doesn't change tokens that were already issued. If a change must apply immediately, look permissions up in your application instead.

## Define the permissions

Permissions are grouped into sets. Define them in your implementation module or its configuration, and encode them in `build_claims/3`:

```elixir
# lib/my_app/guardian.ex

defmodule MyApp.Guardian do
  use Guardian,
    otp_app: :my_app,
    permissions: %{
      default: [:public_profile, :user_about_me],
      user_actions: %{books: 0b1, fitness: 0b100, music: 0b1000}
    }

  use Guardian.Permissions, encoding: Guardian.Permissions.BitwiseEncoding

  @impl Guardian
  def subject_for_token(user, _claims), do: {:ok, to_string(user.id)}

  @impl Guardian
  def resource_from_claims(%{"sub" => id}), do: MyApp.Accounts.fetch_user(id)

  @impl Guardian
  def build_claims(claims, _resource, opts) do
    {:ok, encode_permissions_into_claims!(claims, Keyword.get(opts, :permissions))}
  end
end
```

A list gives each permission a bit based on its position. A map sets the bits yourself. Tokens store only the bits, so changing them changes what existing tokens mean. Add new permissions to the end of a list, and never reuse or reorder them.

Permissions are read when the module is compiled. If you keep them in configuration, use `config/config.exs`, not `config/runtime.exs`.

## Grant permissions

`build_claims/3` above reads the `:permissions` option:

```elixir
{:ok, token, claims} =
  MyApp.Guardian.encode_and_sign(user, %{}, permissions: %{default: [:public_profile], user_actions: [:books]})
```

They are stored in the `"pem"` claim. Granting a permission that isn't defined raises `Guardian.Permissions.PermissionNotFoundError`.

## Check permissions in a plug

Use `Guardian.Permissions` after a [pipeline](plug-pipelines.html) that verifies the token:

```elixir
# The token needs all of these
plug Guardian.Permissions, ensure: %{default: [:public_profile], user_actions: [:books]}

# The token needs everything in at least one of these
plug Guardian.Permissions,
  one_of: [
    %{default: [:public_profile], user_actions: [:books]},
    %{default: [:public_profile], user_actions: [:music]}
  ]
```

If the check fails, the error handler is called with `{:unauthorized, :insufficient_permission}`, or `{:unauthorized, :missing_claims}` if there is no token, and the connection is halted.

## Check permissions in code

```elixir
permissions = MyApp.Guardian.decode_permissions_from_claims(claims)

MyApp.Guardian.all_permissions?(permissions, %{user_actions: [:books, :music]})
MyApp.Guardian.any_permissions?(permissions, %{user_actions: [:books, :music]})
```

In a controller, get the claims with `MyApp.Guardian.Plug.current_claims(conn)`.

## Encoding

By default a set is stored as an integer. To store permissions another way, implement the `Guardian.Permissions.PermissionEncoding` behaviour and pass your module as `:encoding`.
