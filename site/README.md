# lumacue.samsec-studio.com

The Lumacue website: home, Support, Privacy Policy and Terms of Use. The app
links to the privacy policy (`PRIVACY_POLICY_URL` build setting).

It's served by a Cloudflare Worker, `lumacue-site`, with the custom domain
`lumacue.samsec-studio.com`. The pages are plain HTML and CSS in this folder;
`worker/build.py` bundles them into `worker/worker.js`.

To publish a change:

```sh
python3 site/worker/build.py
curl -X PUT "https://api.cloudflare.com/client/v4/accounts/<account id>/workers/scripts/lumacue-site" \
  -H "Authorization: Bearer <API token>" \
  -F 'metadata={"main_module":"worker.js","compatibility_date":"2026-12-01","bindings":[{"type":"r2_bucket","name":"LUTS","bucket_name":"lumacue-luts"}]};type=application/json' \
  -F "worker.js=@site/worker/worker.js;type=application/javascript+module"
```

Keep the `LUTS` binding when deploying: without it `/luts/` returns 404.

## LUT packs

The app's downloadable LUT packs are served from the `lumacue-luts` R2
bucket at `https://lumacue.samsec-studio.com/luts/v1/`. The Worker serves
only `.cube`, `.json` and `.txt` files there, read only.

To change or add packs, edit `tools/make_lut_packs.py`, then:

```sh
python3 tools/make_lut_packs.py            # writes build/luts/v1
# upload every file in build/luts/v1 to the bucket under v1/, for example:
cd build/luts/v1
for f in */*.cube license.txt catalog.json; do
  curl -X PUT "https://api.cloudflare.com/client/v4/accounts/<account id>/r2/buckets/lumacue-luts/objects/v1/$f" \
    -H "Authorization: Bearer <API token>" --data-binary @"$f"
done
```

Upload the `.cube` files before `catalog.json`, so the app never lists a
file that isn't there yet. Files are cached for a day, so give a changed
LUT a new file name instead of replacing it.
