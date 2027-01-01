const { test, mock } = require('node:test');
const assert = require('node:assert/strict');
const { watchPageChanges } = require('../../public/javascripts/page-changes');

test('reports a change once and then stops polling', async (t) => {
  t.mock.timers.enable({ apis: ['setInterval'] });
  const answers = ['abc', 'def'];
  const fetch = mock.fn(async () => ({ ok: true, text: async () => answers.shift() }));
  t.mock.method(globalThis, 'fetch', fetch);
  let changes = 0;

  watchPageChanges('/page/sha1', 'abc', () => changes++, 1000);
  for (let i = 0; i < 3; i++) {
    t.mock.timers.tick(1000);
    await new Promise(setImmediate);
  }

  assert.equal(changes, 1);
  assert.equal(fetch.mock.callCount(), 2);
  assert.equal(fetch.mock.calls[0].arguments[0], '/page/sha1');
});

test('ignores failed requests', async (t) => {
  t.mock.timers.enable({ apis: ['setInterval'] });
  t.mock.method(globalThis, 'fetch', async () => ({ ok: false, text: async () => 'Not authorized' }));
  let changes = 0;

  const timer = watchPageChanges('/page/sha1', 'abc', () => changes++, 1000);
  t.mock.timers.tick(1000);
  await new Promise(setImmediate);
  clearInterval(timer);

  assert.equal(changes, 0);
});

test('retries a network failure and stops with a warning when logged out', async (t) => {
  t.mock.timers.enable({ apis: ['setInterval'] });
  const fetch = mock.fn(async () => ({ ok: false, status: 401 }));
  fetch.mock.mockImplementationOnce(async () => { throw new TypeError('offline'); });
  t.mock.method(globalThis, 'fetch', fetch);
  const warnings = [];

  watchPageChanges('/page/sha1', 'abc', loggedOut => warnings.push(loggedOut), 1000);
  for (let i = 0; i < 3; i++) {
    t.mock.timers.tick(1000);
    await new Promise(setImmediate);
  }

  assert.deepEqual(warnings, [true]);
  assert.equal(fetch.mock.callCount(), 2);
});

test('only warns about being logged out without a sha1', async (t) => {
  t.mock.timers.enable({ apis: ['setInterval'] });
  const answers = [{ ok: true, status: 200 }, { ok: false, status: 0, type: 'opaqueredirect' }];
  const fetch = mock.fn(async () => answers.shift());
  t.mock.method(globalThis, 'fetch', fetch);
  const warnings = [];

  watchPageChanges('/user', undefined, loggedOut => warnings.push(loggedOut), 1000);
  for (let i = 0; i < 3; i++) {
    t.mock.timers.tick(1000);
    await new Promise(setImmediate);
  }

  assert.deepEqual(warnings, [true]);
  assert.equal(fetch.mock.callCount(), 2);
});
