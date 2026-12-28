/* Warns while editing when someone else saves the page, like the Rails-era
   check_for_changes poll. Saving would be rejected anyway, this just says so
   before more work goes into the draft. */
function watchPageChanges(url, sha1, onChange, interval = 30000) {
  const timer = setInterval(async () => {
    let response;
    try {
      response = await fetch(url, { cache: 'no-store' });
      if (response.status !== 403 && (!response.ok || (await response.text()) === sha1)) return;
    } catch {
      // Retry transient network failures on the next poll.
      return;
    }
    clearInterval(timer);
    onChange(response.status);
  }, interval);
  return timer;
}

if (typeof module !== 'undefined') module.exports = { watchPageChanges };

if (typeof document !== 'undefined') {
  const form = document.getElementById('page-content').form;
  const notice = document.getElementById('page-changed');
  watchPageChanges(`${form.getAttribute('action')}/sha1`, form.elements.sha1.value, status => {
    if (status === 403) {
      notice.querySelector('.error').textContent = 'Du har inte längre tillgång till sidan. Kopiera ditt utkast innan du lämnar sidan.';
    }
    notice.hidden = false;
  });
}
