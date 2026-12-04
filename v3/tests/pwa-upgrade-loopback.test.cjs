const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { createServer } = require('node:http');
const { once } = require('node:events');
const path = require('node:path');
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright');

test('an existing PWA worker is replaced and its next navigation fetches the new release', async () => {
  const root = path.resolve(__dirname, '../..');
  const worker = readFileSync(path.join(root,'sw.js'),'utf8');
  const manifest = readFileSync(path.join(root,'manifest.webmanifest'),'utf8');
  let generation = 1;
  let online = true;
  const server = createServer((request,response) => {
    if (!online) return request.socket.destroy();
    if (request.url === '/manifest.webmanifest') {
      response.setHeader('Content-Type','application/manifest+json');
      return response.end(manifest);
    }
    if (request.url === '/sw.js') {
      response.setHeader('Content-Type','text/javascript');
      const source = generation === 1 ? worker.replace("fetch(event.request,{cache:'no-cache'})","fetch(event.request)") : worker;
      return response.end(source + "\nself.addEventListener('message',e=>e.ports[0].postMessage(" + generation + "));");
    }
    response.setHeader('Content-Type','text/html');
    response.setHeader('Cache-Control','public, max-age=600');
    response.end('<meta charset=utf-8><link rel=manifest href="/manifest.webmanifest"><h1>Versão '+generation+'</h1>');
  });
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  const origin = 'http://127.0.0.1:' + server.address().port;
  let browser;
  try {
    browser = await chromium.launch({headless:true});
    const page = await browser.newPage();
    await page.goto(origin + '/v3/');
    await page.evaluate(() => navigator.serviceWorker.register('/sw.js',{scope:'/'}));
    await page.waitForFunction(() => Boolean(navigator.serviceWorker.controller));
    const reportedGeneration = () => page.evaluate(async () => {
      const channel = new MessageChannel();
      return new Promise(resolve => {
        channel.port1.onmessage = event => resolve(event.data);
        navigator.serviceWorker.controller.postMessage('generation',[channel.port2]);
      });
    });
    assert.equal(await reportedGeneration(),1);
    await page.reload();
    assert.equal(await page.locator('h1').textContent(),'Versão 1');
    generation = 2;
    await page.evaluate(async () => {
      const changed = new Promise(resolve => navigator.serviceWorker.addEventListener('controllerchange',resolve,{once:true}));
      const registration = await navigator.serviceWorker.ready;
      await registration.update();
      await changed;
    });
    assert.equal(await reportedGeneration(),2);
    await page.reload();
    assert.equal(await page.locator('h1').textContent(),'Versão 2');
    online = false;
    const offline = await page.reload();
    assert.equal(offline.status(),503);
    assert.equal(await page.locator('h2').textContent(),'XRMOVI está offline');
  } finally {
    await browser?.close();
    await new Promise(resolve => server.close(resolve));
  }
});
