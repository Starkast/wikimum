const puppeteer = require('puppeteer-core');

// The first start of Chromium on a CI runner can take more than 30 s. Call this
// from a top-level `before`, so that doesn't count against a test's timeout.
const LAUNCH_TIMEOUT = 120000;

function launchBrowser() {
  return puppeteer.launch({
    executablePath: '/usr/bin/chromium',
    headless: true,
    timeout: LAUNCH_TIMEOUT,
    // Show Chromium's own errors when it doesn't start
    dumpio: true,
    args: [
      '--no-sandbox',
      '--disable-setuid-sandbox',
      // /dev/shm is too small on GitHub Actions runners, Chromium crashes
      '--disable-dev-shm-usage',
      '--disable-gpu',
    ],
  });
}

module.exports = { launchBrowser };
