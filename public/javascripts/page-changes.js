/* Warns while editing when someone else saves the page, like the Rails-era
   check_for_changes poll, or when the login has ended. Saving would be rejected
   anyway, this just says so before more work goes into the draft. A new page has
   no sha1, so only the login matters. */
function watchPageChanges(url, sha1, onChange, interval = 30000) {
  const timer = setInterval(async () => {
    let response, loggedOut;
    try {
      response = await fetch(url, { cache: 'no-store', redirect: 'manual' });
      loggedOut = response.status === 401 || response.type === 'opaqueredirect';
      if (!loggedOut && (!sha1 || !response.ok || (await response.text()) === sha1)) return;
    } catch {
      // Retry transient network failures on the next poll.
      return;
    }
    clearInterval(timer);
    onChange(loggedOut);
  }, interval);
  return timer;
}

if (typeof module !== 'undefined') module.exports = { watchPageChanges };

if (typeof document !== 'undefined') {
  const form = document.getElementById('page-content').form;
  const notice = document.getElementById('page-changed');
  const sha1 = form.elements.sha1?.value;
  watchPageChanges(sha1 ? `${form.getAttribute('action')}/sha1` : '/user', sha1, loggedOut => {
    if (loggedOut) {
      notice.querySelector('.error').textContent = 'Du är inte längre inloggad. Kopiera ditt utkast innan du lämnar sidan.';
    }
    notice.hidden = false;
  });
}
