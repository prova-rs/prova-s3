# prova-s3

A blob resource plugin for [Prova](https://github.com/prova-rs/prova): an S3-compatible object
store for proofs.

It provisions an ephemeral [RustFS](https://github.com/rustfs/rustfs) container
(`rustfs/rustfs:1.0.7`, pinned by digest), waits until it answers signed requests, and drives it
over the S3 HTTP API with the host's `curl --aws-sigv4`. The client speaks plain S3, so it needs no
client image and works against any S3-compatible server.

Earlier versions ran MinIO and its `mc` client. Both `minio/minio` and `minio/mc` are no longer
published, so the package moved to RustFS.

## Use it

Declare the plugin in your `prova.toml`:

```toml
[plugins]
s3 = "prova-rs/prova-s3@v1"   # org/repo shorthand (fetched, pinned, cached)
```

Then in a test:

```lua
local s3 = require("s3")

local resource = prova.fixture("s3", Scope.File, function(ctx)
  return s3.container(ctx)          -- provisions, waits, attaches a client, ties teardown
end)

prova.group("example", { requires = { "docker" } }, function(g)
  g:test("does the thing", function(t)
    local r = t:use(resource)
    -- r.client:...   -- drive it
    t:expect(r.url):matches("^http://")
  end)
end)
```

Hand `r.url` (a `http://…` endpoint) to the app under test via its env, and assert the effect
either through the app's API (black-box) or directly with the client here.

## API

`s3.container(ctx, opts?)` → `{ client, url, container, access_key, secret_key }`

- `url`: `http://127.0.0.1:<port>`, the endpoint for the app under test. Use path-style
  addressing and any region; the proofs sign for `us-east-1`.
- `access_key`, `secret_key`: the credentials the app under test signs with.
- `container`: the Docker handle (`:host_port`, `:run`, `:logs`, and so on).
- `client`: `make_bucket(name)`, `put(bucket, key, content)`, `get(bucket, key)`,
  `list(bucket)` and `remove(bucket, key)`. `make_bucket` is idempotent.

`opts`:

- `bucket`: the default bucket, created before the resource is returned. Default `prova`.
- `access_key`, `secret_key`: default `minioadmin` / `minioadmin`.
- `image`, `tag`, `timeout`: the `prova.containerized` options. Another S3 server works only if
  it takes the same credential variables (`RUSTFS_ACCESS_KEY`, `RUSTFS_SECRET_KEY`) and port 9000.

## Requirements

Docker, and `curl` 7.75 or later on the host (for `--aws-sigv4`), at test time. Gate tests with `requires = { "docker" }` so they skip cleanly where the daemon
is absent.

## Develop

```bash
prova                       # runs tests/ against ./s3.lua (needs Docker)
prova package lint s3.lua
```

MIT licensed.
