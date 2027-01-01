# prova-s3

An object-store package for [Prova](https://github.com/prova-rs/prova): an S3-compatible object
store for proofs.

It provisions an ephemeral [RustFS](https://github.com/rustfs/rustfs) container
(`rustfs/rustfs:1.0.7`, pinned by digest), waits until it answers signed requests, and drives it
over the S3 HTTP API with the host's `curl --aws-sigv4`. The client speaks plain S3, so it needs no
client image and works against any S3-compatible server.

Earlier versions ran MinIO and its `mc` client. Both `minio/minio` and `minio/mc` are no longer
published, so the package moved to RustFS.

## Use it

Declare the package in your `prova.toml` (prova 0.30.51 or later):

```toml
[dependencies]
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
- `image`, `tag`, `timeout`: the `prova.containerized` options. To run another image, pass a whole
  `image` (with `tag` if that image names none). `tag` alone is refused, because the default
  image is pinned by digest. Another S3 server works only if it takes the same credential
  variables (`RUSTFS_ACCESS_KEY`, `RUSTFS_SECRET_KEY`) and port 9000.

## Requirements

Docker, and `curl` 7.75 or later on the host (for `--aws-sigv4`), at test time. Gate tests with
`requires = { "docker" }` so they skip cleanly where the daemon is absent.

## Design

The package's contract lives in [`docs/design/contract.md`](docs/design/contract.md), declared as
Prova's spec source in `prova.toml`. Each normative statement there carries a `<!-- claim: id -->`
anchor, and each proof in `tests/` names the claims it proves with `covers`. CI fails if a claim
has no passing proof, or a proof has no claim.

## Develop

```bash
prova                      # run tests/ against ./s3.lua (needs Docker)
prova package lint s3.lua  # check the namespacing grammar
prova attest               # every claim proven by a proof that passed in the last run
prova specs backfill       # every proof backed by a claim
```

When you change the API, update the contract first, then the proof that covers the claim, then the
code.

MIT licensed.
