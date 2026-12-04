# PRO UNLOCK PERMANENTLY – IMEI TAC starter

This starter adds a **TAC / brand / model lookup only**. It does NOT perform iCloud,
blacklist, carrier-lock, finance, or lost/stolen checks.

## Files
- `api/imei.js` – Vercel serverless endpoint. The provider key stays server-side.
- `public/imei-check-demo.html` – standalone test page for the endpoint.

## Deploy requirements
1. The project must be deployed as a Vercel project from source (Git or Vercel CLI),
   not only as a static Vercel Drop upload.
2. Place `api/imei.js` in the project root's `api/` folder.
3. Place the demo page in `public/` (or merge its form into the existing site design).
4. In Vercel → Project → Settings → Environment Variables, add:
   - Name: `IMEICHECK_API_KEY`
   - Value: the approved key issued by imeicheck.com
   Select Production (and Preview if desired), then redeploy.
5. Test the endpoint by submitting an IMEI on the page.

Never put the API key in HTML, browser JavaScript, Git, screenshots, or chat.
If the free provider has not issued the key yet, the endpoint safely reports that
the service is not activated.

Provider documentation: https://imeicheck.com/imei-tac-database-info/
Free API limits and terms are controlled by the provider and may change.
