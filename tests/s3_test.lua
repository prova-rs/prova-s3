-- The prova-s3 proof suite: each claim in docs/design/contract.md, proven against a real RustFS
-- container through the curl SigV4 client, the way a consumer uses it. Requires docker; skips
-- otherwise.
--
-- Each proof names the claims it proves with `covers`, so `prova attest` can check that every claim
-- was proven and `prova specs backfill` that every proof is backed by a claim.

local s3 = require("s3")
local C = "docs/design/contract.md#"
local DOCKER = { "docker" }

local blob = prova.fixture("s3", Scope.File, function(ctx)
  return s3.container(ctx)
end)

-- A second container proving the options surface: custom default bucket and credentials.
local custom = prova.fixture("s3-custom", Scope.File, function(ctx)
  return s3.container(ctx, {
    bucket = "artifacts", access_key = "orgadmin", secret_key = "orgsecret1",
  })
end)

-- A signed request from the host with plain curl: what an app under test does.
local function signed(url, access, secret, path)
  return shell.run({
    "curl", "-sS", "--fail-with-body", "--aws-sigv4", "aws:amz:us-east-1:s3",
    "--user", access .. ":" .. secret, url .. path,
  })
end

local function sorted(list)
  table.sort(list)
  return list
end

prova.test("container returns the resource, ready, with the default bucket", {
  requires = DOCKER,
  covers = { C .. "provisions-a-resource", C .. "ready-when-returned", C .. "default-bucket" },
}, function(t)
  local r = t:use(blob)
  t:expect(type(r.client)):equals("table")
  t:expect(type(r.url)):equals("string")
  t:expect(r.container):never():is_nil()
  t:expect(type(r.access_key)):equals("string")
  t:expect(type(r.secret_key)):equals("string")
  -- The first call after container() returns, with no wait or retry of our own: the default
  -- bucket is already there.
  t:expect(r.client:list("prova")):equals({})
end)

local PINNED = "rustfs/rustfs:1.0.7@sha256:69bd3c4d8d79b74723bfd68c9fbd9085155d4d4b44a5a136d87502f3075cc68c"

prova.test("the default image is rustfs/rustfs:1.0.7, pinned by digest", {
  requires = DOCKER,
  covers = { C .. "default-image" },
}, function(t)
  local r = t:use(blob)
  t:expect(r.container:run({ "rustfs", "--version" })):contains("rustfs 1.0.7")
  -- Docker records the reference the container was created from, exactly as written.
  local ref = shell.run({ "docker", "inspect", "-f", "{{.Config.Image}}", r.container.id })
  t:expect((ref.stdout:gsub("%s+$", ""))):equals(PINNED)
end)

prova.test("opts.image replaces the pinned default; opts.tag alone is refused beside its digest", {
  requires = DOCKER,
  covers = { C .. "image-options" },
}, function(t)
  -- A whole opts.image replaces the default; opts.tag applies to an image that names no tag.
  local other = s3.container(t, { image = "rustfs/rustfs", tag = "1.0.7" })
  local ref = shell.run({ "docker", "inspect", "-f", "{{.Config.Image}}", other.container.id })
  t:expect((ref.stdout:gsub("%s+$", ""))):equals("rustfs/rustfs:1.0.7")
  t:expect(other.client:list("prova")):equals({})

  -- opts.tag without opts.image lands beside the default's digest, and prova refuses it, naming both.
  local ok, err = pcall(s3.container, t, { tag = "1.0.6" })
  t:expect(ok):is_false()
  t:expect(tostring(err)):contains("1.0.6")
  t:expect(tostring(err)):contains("sha256:69bd3c4d")
end)

prova.test("an app on the host reaches the S3 API at url with the credentials", {
  requires = { "docker", "curl" },
  covers = { C .. "host-url" },
}, function(t)
  local r = t:use(blob)
  local port = r.url:match("^http://127%.0%.0%.1:(%d+)$")
  t:expect(port, "url is http://127.0.0.1:PORT"):never():is_nil()
  t:expect(tonumber(port)):equals(tonumber(r.container:host_port(9000)))

  r.client:put("prova", "reach.txt", "from the host")
  local res = signed(r.url, r.access_key, r.secret_key, "/prova/reach.txt")
  t:expect(res.code):equals(0)
  t:expect(res.stdout):equals("from the host")
  r.client:remove("prova", "reach.txt")
end)

prova.test("credentials default to minioadmin, custom ones are honored, and a wrong secret is refused", {
  requires = { "docker", "curl" },
  covers = { C .. "credentials", C .. "default-bucket" },
}, function(t)
  local r = t:use(blob)
  t:expect(r.access_key):equals("minioadmin")
  t:expect(r.secret_key):equals("minioadmin")

  local c = t:use(custom)
  t:expect(c.access_key):equals("orgadmin")
  t:expect(c.secret_key):equals("orgsecret1")
  -- The factory pre-created the custom default bucket, and the client signs with the custom
  -- credentials the server enforces.
  c.client:put("artifacts", "build.log", "ok")
  t:expect(c.client:get("artifacts", "build.log")):equals("ok")
  t:expect(c.client:list("artifacts")):equals({ "build.log" })

  -- The server enforces them: the default secret is wrong for this server.
  local wrong = signed(c.url, "orgadmin", "minioadmin", "/")
  t:expect(wrong.code):never():equals(0)
  t:expect(wrong.stdout):contains("SignatureDoesNotMatch")
  c.client:remove("artifacts", "build.log")
end)

prova.test("make_bucket creates on demand and is idempotent", {
  requires = DOCKER,
  covers = { C .. "make-bucket" },
}, function(t)
  local c = t:use(blob).client
  c:make_bucket("fresh")
  t:expect(c:list("fresh")):equals({})
  local ok = pcall(function() c:make_bucket("fresh") end)
  t:expect(ok, "re-creating a bucket does not raise"):is_true()
  c:put("fresh", "a.txt", "a")
  t:expect(c:list("fresh")):equals({ "a.txt" })
  c:remove("fresh", "a.txt")
end)

prova.test("put stores content byte for byte, and get returns it", {
  requires = DOCKER,
  covers = { C .. "put-get" },
}, function(t)
  local c = t:use(blob).client
  local content = 'line one\nline "two" with quotes\n\ttabbed — unicode: ✓\0after a NUL\n'
  c:put("prova", "fidelity.bin", content)
  t:expect(c:get("prova", "fidelity.bin")):equals(content)
  c:put("prova", "empty.txt", "")
  t:expect(c:get("prova", "empty.txt")):equals("")
  c:remove("prova", "fidelity.bin")
  c:remove("prova", "empty.txt")
end)

prova.test("keys with slashes, spaces and URL or XML specials are one key throughout", {
  requires = DOCKER,
  covers = { C .. "keys" },
}, function(t)
  local c = t:use(blob).client
  c:make_bucket("keys")
  local keys = { "dir/sub/file.txt", "with space.txt", "a&b<c>.txt", "q?x=1+2.txt", "ünï ✓.txt" }
  for i, k in ipairs(keys) do c:put("keys", k, "v" .. i) end
  for i, k in ipairs(keys) do t:expect(c:get("keys", k), k):equals("v" .. i) end
  t:expect(sorted(c:list("keys"))):equals(sorted({ table.unpack(keys) }))
  for _, k in ipairs(keys) do c:remove("keys", k) end
  t:expect(c:list("keys")):equals({})
end)

prova.test("put overwrites: the latest content wins, and no key is added", {
  requires = DOCKER,
  covers = { C .. "overwrite" },
}, function(t)
  local c = t:use(blob).client
  c:make_bucket("versioned")
  c:put("versioned", "v.txt", "first")
  c:put("versioned", "v.txt", "second")
  t:expect(c:get("versioned", "v.txt")):equals("second")
  t:expect(c:list("versioned")):equals({ "v.txt" })
  c:remove("versioned", "v.txt")
end)

prova.test("list returns every key, across pages", {
  requires = DOCKER,
  covers = { C .. "list" },
}, function(t)
  local c = t:use(blob).client
  c:make_bucket("many")
  t:expect(c:list("many")):equals({})
  -- ListObjectsV2 returns at most 1000 keys a page, so 1001 keys take two.
  local want = {}
  for i = 1, 1001 do
    local k = string.format("k/%04d", i)
    want[#want + 1] = k
    c:put("many", k, "x")
  end
  local got = c:list("many")
  t:expect(#got):equals(1001)
  t:expect(sorted(got)):equals(want)
end)

prova.test("remove deletes the object, and removing a miss is a no-op", {
  requires = DOCKER,
  covers = { C .. "remove" },
}, function(t)
  local c = t:use(blob).client
  c:make_bucket("removal")
  c:put("removal", "doomed.txt", "x")
  c:remove("removal", "doomed.txt")
  t:expect(c:list("removal")):equals({})
  local ok = pcall(function() c:remove("removal", "never-was.txt") end)
  t:expect(ok, "removing a missing key does not raise"):is_true()
end)

prova.test("a refused request raises with the S3 error code", {
  requires = DOCKER,
  covers = { C .. "errors-raise" },
}, function(t)
  local c = t:use(blob).client
  local ok, err = pcall(function() return c:get("prova", "never-was.txt") end)
  t:expect(ok):is_false()
  t:expect(tostring(err)):contains("NoSuchKey")
  ok, err = pcall(function() return c:list("no-such-bucket") end)
  t:expect(ok):is_false()
  t:expect(tostring(err)):contains("NoSuchBucket")
end)
