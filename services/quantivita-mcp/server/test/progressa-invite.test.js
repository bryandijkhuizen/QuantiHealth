import assert from 'node:assert/strict';
import { once } from 'node:events';
import test from 'node:test';
import express from 'express';
import { registerProgressaInviteRoute } from '../src/progressa-invite.js';

test('an invite link opens the profile, and nothing else gets onto the page', async (t) => {
  const app = express();
  registerProgressaInviteRoute(app);
  const server = app.listen(0, '127.0.0.1');
  t.after(() => server.close());
  await once(server, 'listening');
  const get = (path) => fetch(`http://127.0.0.1:${server.address().port}/invite/${path}`);
  const page = await get('@Ann_1');
  assert.equal(page.status, 200);
  assert.match(page.headers.get('content-security-policy'), /default-src 'none'/);
  assert.match(await page.text(), /href="progressa:\/\/profile\/ann_1"/);
  for (const bad of ['%3Cscript%3E', 'ab', 'a%22onclick', 'x'.repeat(21)]) assert.equal((await get(bad)).status, 404);
});
