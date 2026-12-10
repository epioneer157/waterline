const form = document.getElementById('support-form');
const status = document.getElementById('support-status');
const submit = form.querySelector('button[type="submit"]');

form.addEventListener('submit', async (event) => {
  event.preventDefault();
  submit.disabled = true;
  status.textContent = 'Sending your message…';
  status.classList.remove('error');
  try {
    const body = new URLSearchParams(new FormData(form));
    const response = await fetch(form.action, { method: 'POST', body });
    if (!response.ok) throw new Error('Support submission failed');
    form.reset();
    status.textContent = 'Message received. We’ll reply by email.';
  } catch {
    status.textContent = 'Your message couldn’t be sent. Try again in a moment.';
    status.classList.add('error');
  } finally {
    submit.disabled = false;
  }
});
