# Contract

This document states what `prova-s3` guarantees to the projects that depend on it. It is the
package's spec.

Each normative statement carries a `<!-- claim: id -->` anchor. A proof in `tests/` names the claims
it proves with `covers`. `prova attest` fails on a claim that no passing proof covers, and `prova
specs backfill` fails on a proof that no claim backs.

## Provisioning

<!-- claim: provisions-a-resource -->
`require("s3").container(ctx, opts)` starts an S3-compatible object store and returns a table with
five fields: `client`, `url`, `container`, `access_key` and `secret_key`.

<!-- claim: default-image -->
The object store is RustFS, from the `rustfs/rustfs:1.0.7` image pinned by digest: the container
runs `rustfs/rustfs:1.0.7@sha256:69bd3c4d8d79b74723bfd68c9fbd9085155d4d4b44a5a136d87502f3075cc68c`.

<!-- claim: image-options -->
`opts.image` replaces the default image; `opts.tag` applies to an `opts.image` that names no tag.
Another server must read `RUSTFS_ACCESS_KEY` and `RUSTFS_SECRET_KEY` and listen on port 9000.
`opts.tag` without `opts.image` is refused, because the default names a digest.

<!-- claim: ready-when-returned -->
`container` returns a server that is ready, with the default bucket already created: the first
request a test sends is answered, with no wait or retry in the test.

<!-- claim: host-url -->
`url` is `http://127.0.0.1:PORT`, where `PORT` is the host port Docker mapped to the container's
port 9000. An application on the host reaches the S3 API at `url`, signing its requests with
`access_key` and `secret_key` (AWS Signature Version 4, region `us-east-1`).

<!-- claim: credentials -->
`access_key` and `secret_key` are the server's credentials: `opts.access_key` and `opts.secret_key`
when given, `minioadmin` otherwise. The server rejects a request signed with any other secret.

<!-- claim: default-bucket -->
The bucket named by `opts.bucket` exists when `container` returns. Without it, the bucket is
`prova`.

Teardown is Prova's: the container is tied to `ctx`, and `prova.containerized` removes it when the
fixture's scope ends.

## The client

The client signs plain S3 requests with the host's `curl --aws-sigv4`, so the host needs curl 7.75
or later and nothing else.

<!-- claim: make-bucket -->
`client:make_bucket(name)` creates a bucket. Creating a bucket that already exists does nothing and
doesn't raise.

<!-- claim: put-get -->
`client:put(bucket, key, content)` stores `content` byte for byte, including newlines, quotes, NUL
bytes and non-ASCII characters, and `client:get(bucket, key)` returns it.

<!-- claim: keys -->
Keys may contain `/`, spaces, and characters that are special in URLs or XML, such as `&`, `?`, `+`
and `<`. `put`, `get`, `list` and `remove` treat them as the same key.

<!-- claim: overwrite -->
A second `put` to the same key replaces its content, and doesn't add a key.

<!-- claim: list -->
`client:list(bucket)` returns every key in the bucket, across as many pages as the server returns,
and `{}` for an empty bucket.

<!-- claim: remove -->
`client:remove(bucket, key)` deletes the object. Removing a key that doesn't exist does nothing and
doesn't raise.

<!-- claim: errors-raise -->
A request the server refuses raises an error whose message includes the server's S3 error code,
such as `NoSuchKey` for a `get` of a missing key, or `NoSuchBucket` for a bucket that doesn't exist.
