-- prova-s3 — an S3-compatible object store for proofs: an ephemeral RustFS server in a container,
-- driven over the S3 HTTP API by the host's `curl --aws-sigv4` (curl 7.75 or later). No native code
-- and no client image: the client speaks plain S3, so it works against any S3-compatible server.
-- Its contract is docs/design/contract.md.
--
--   local s3 = require("s3")
--   local blob = s3.container(ctx)                     -- { client, url, container, access_key, secret_key }
--   blob.client:put("prova", "hello.txt", "hi there")  -- default bucket "prova" already exists
--   blob.client:get("prova", "hello.txt")              -- "hi there"
--   blob.client:list("prova")                          -- { "hello.txt" }

local DEFAULT_ACCESS = "minioadmin"
local DEFAULT_SECRET = "minioadmin"
local REGION = "us-east-1"

-- Percent-encode a key for a path-style URL, keeping "/" as the separator.
local function encode_key(key)
  return (key:gsub("[^%w%-%._~/]", function(c) return string.format("%%%02X", c:byte()) end))
end

local function decode_xml(s)
  return (s:gsub("&#(%d+);", function(n) return utf8.char(tonumber(n)) end)
           :gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&apos;", "'")
           :gsub("&amp;", "&"))
end

-- One signed S3 request through the host's curl. The argv form passes content without a shell, and
-- `stdin` carries a put's body byte for byte. `--fail-with-body` makes any 4xx/5xx a non-zero exit
-- while keeping S3's XML error on stdout, so a failure names its S3 error code.
local function request(conn, method, path, opts)
  opts = opts or {}
  local argv = {
    "curl", "-sS", "--fail-with-body", "-X", method,
    "--aws-sigv4", "aws:amz:" .. REGION .. ":s3",
    "--user", conn.access .. ":" .. conn.secret,
  }
  if opts.body ~= nil then
    argv[#argv + 1] = "--data-binary"
    argv[#argv + 1] = "@-"
  end
  argv[#argv + 1] = conn.url .. path
  local r = shell.run(argv, opts.body ~= nil and { stdin = opts.body } or nil)
  if r.code ~= 0 and not (opts.allow and r.stdout:find(opts.allow, 1, true)) then
    error(string.format("s3: %s %s failed (curl exit %d): %s%s", method, path, r.code, r.stdout, r.stderr), 2)
  end
  return r.stdout
end

local function make_client(conn)
  local client = {}

  -- Idempotent: RustFS answers a repeat create with 200, other servers with 409
  -- BucketAlreadyOwnedByYou; both mean the bucket is ours.
  function client:make_bucket(name)
    request(conn, "PUT", "/" .. name, { allow = "BucketAlreadyOwnedByYou" })
    return self
  end

  function client:put(bucket, key, content)
    request(conn, "PUT", "/" .. bucket .. "/" .. encode_key(key), { body = content })
    return self
  end

  function client:get(bucket, key)
    return request(conn, "GET", "/" .. bucket .. "/" .. encode_key(key))
  end

  -- ListObjectsV2, following continuation tokens so a bucket of any size lists in full.
  function client:list(bucket)
    local keys, token = {}, nil
    repeat
      local query = "?list-type=2"
      if token then query = query .. "&continuation-token=" .. encode_key(token):gsub("/", "%%2F") end
      local xml = request(conn, "GET", "/" .. bucket .. query)
      for k in xml:gmatch("<Key>(.-)</Key>") do keys[#keys + 1] = decode_xml(k) end
      local truncated = xml:match("<IsTruncated>(%a+)</IsTruncated>") == "true"
      token = truncated and decode_xml(xml:match("<NextContinuationToken>(.-)</NextContinuationToken>") or "") or nil
    until not token or token == ""
    return keys
  end

  function client:remove(bucket, key)
    request(conn, "DELETE", "/" .. bucket .. "/" .. encode_key(key))
    return self
  end

  function client:close() end

  return client
end

local s3 = prova.containerized{
  name = "s3",
  -- RustFS 1.0.7, pinned by its amd64/arm64 index digest. prova >= 0.30.51 pulls `name:tag@sha256:...`
  -- exactly as written. No separate `tag`: prova refuses a tag beside a digest, so to run another
  -- version pass a whole `opts.image` (with `opts.tag` if that image names no tag).
  image = "rustfs/rustfs:1.0.7@sha256:69bd3c4d8d79b74723bfd68c9fbd9085155d4d4b44a5a136d87502f3075cc68c",
  port = 9000, timeout = "60s",
  env = function(opts)
    return {
      RUSTFS_ACCESS_KEY = opts.access_key or DEFAULT_ACCESS,
      RUSTFS_SECRET_KEY = opts.secret_key or DEFAULT_SECRET,
    }
  end,
  url = function(hp) return "http://127.0.0.1:" .. hp end,
  -- Credentials are resource fields beyond the trio (the app under test needs them to reach S3), via
  -- the `extra` hook → `resource.access_key` / `resource.secret_key`.
  extra = function(_url, opts)
    return {
      access_key = opts.access_key or DEFAULT_ACCESS,
      secret_key = opts.secret_key or DEFAULT_SECRET,
    }
  end,
  -- A signed ListBuckets is the readiness gate: it raises until the server answers with the
  -- configured credentials (prova.retry loops). Then the default bucket is created.
  client = function(url, opts, _container)
    local conn = {
      url = url,
      access = opts.access_key or DEFAULT_ACCESS,
      secret = opts.secret_key or DEFAULT_SECRET,
    }
    request(conn, "GET", "/")
    local client = make_client(conn)
    client:make_bucket(opts.bucket or "prova")
    return client
  end,
}

return s3
