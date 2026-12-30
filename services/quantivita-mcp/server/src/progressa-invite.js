// The page behind an invite link: opens the profile in Progressa, or tells how to get the app.
// It looks nothing up, so it does not tell whether a handle exists.
const APP_STORE_URL = process.env.PROGRESSA_APP_STORE_URL || 'https://apps.apple.com/search?term=progressa';

export function registerProgressaInviteRoute(app) {
  app.get('/invite/:handle', (request, response) => {
    const handle = request.params.handle.replace(/^@/, '').toLowerCase();
    if (!/^[a-z0-9][a-z0-9_]{2,19}$/.test(handle)) {
      response.status(404).type('text/plain').send('This invite link is not complete.');
      return;
    }
    response.set({
      'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
      'Referrer-Policy': 'no-referrer', 'X-Robots-Tag': 'noindex', 'Cache-Control': 'public, max-age=3600',
    });
    response.type('html').send(`<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark"><title>Follow @${handle} on Progressa</title>
<meta property="og:title" content="Follow @${handle} on Progressa"><meta property="og:description" content="Strength training with friends.">
<style>
  body { font: 17px/1.5 -apple-system, system-ui, sans-serif; display: grid; place-items: center; min-height: 100vh; margin: 0; text-align: center; }
  main { padding: 24px; max-width: 22rem; } h1 { font-size: 1.5rem; }
  a { display: block; margin-top: 12px; padding: 14px; border-radius: 14px; text-decoration: none; color: CanvasText; border: 1px solid; }
</style></head><body><main>
<h1>Follow @${handle} on Progressa</h1><p>Open this page on the iPhone that has Progressa.</p>
<a href="progressa://profile/${handle}">Open in Progressa</a>
<a href="${APP_STORE_URL}">Get Progressa</a>
</main></body></html>`);
  });
}
