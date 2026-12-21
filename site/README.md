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
  -F 'metadata={"main_module":"worker.js","compatibility_date":"2026-12-01"};type=application/json' \
  -F "worker.js=@site/worker/worker.js;type=application/javascript+module"
```

Or with Wrangler: `npx wrangler deploy site/worker/worker.js --name lumacue-site --compatibility-date 2026-12-01`.
