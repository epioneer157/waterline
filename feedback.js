import { handleAuthCallback, login, logout, requestPasswordRecovery, signup, updateUser } from '@netlify/identity';

const get = id => document.getElementById(id);
const accountStatus = get('account-status');
const accountAction = get('account-action');
const boardStatus = get('board-status');
const board = get('requests');
const ideaDialog = get('idea-dialog');
const ideaForm = get('idea-form');
const ideaStatus = get('idea-status');
const dialog = get('auth-dialog');
const authForm = get('auth-form');
const authStatus = get('auth-status');
const password = authForm.elements.password;
const email = authForm.elements.email;
const authSubmit = get('auth-submit');
const reviewing = new URLSearchParams(location.search).get('review') === '1';
const reviewStatus = get('review-status');
const reviewList = get('review-requests');

function clearReview() {
  reviewList.replaceChildren();
}
const reviewAccount = get('review-account-action');
let activeReview = false;
let signedIn = false;
let mode = 'login';
let refreshVersion = 0;
let voting = false;

function message(target, text = '', error = false) {
  target.textContent = text;
  target.classList.toggle('error', error);
}

async function api(body) {
  const options = body ? { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) } : {};
  const response = await fetch(reviewing ? '/api/feedback?review=1' : '/api/feedback', options);
  const data = await response.json().catch(() => null);
  if (!response.ok || !data || (!body && !Array.isArray(data.requests))) {
    const error = new Error(data?.error || 'Feedback is temporarily unavailable. Please try again.');
    error.status = response.status;
    throw error;
  }
  return data;
}

function render({ signedIn: activeSession, canReview, requests }) {
  signedIn = activeSession;
  get('review-link').hidden = !canReview;
  accountStatus.textContent = signedIn ? 'Signed in to the feedback board' : 'Sign in to vote or suggest a feature.';
  accountAction.textContent = signedIn ? 'Sign out' : 'Sign in';
  accountAction.hidden = false;
  board.replaceChildren();
  if (requests.length === 0) {
    const empty = document.createElement('div');
    empty.className = 'empty';
    const title = document.createElement('h3');
    title.textContent = 'No requests yet';
    const detail = document.createElement('p');
    detail.textContent = 'Have something in mind? Share the first idea.';
    empty.append(title, detail);
    board.append(empty);
    return;
  }
  for (const request of requests) {
    const item = get('request-template').content.cloneNode(true);
    item.querySelector('h3').textContent = request.title;
    item.querySelector('p').textContent = request.details;
    item.querySelector('[data-count]').textContent = request.votes;
    const button = item.querySelector('button');
    button.setAttribute('aria-label', `${request.voted ? 'Voted for' : 'Vote for'} ${request.title}, ${request.votes} ${request.votes === 1 ? 'vote' : 'votes'}`);
    if (request.voted) {
      button.dataset.voted = '';
      button.disabled = true;
      item.querySelector('[data-vote-label]').textContent = 'Voted';
    }
    button.addEventListener('click', () => vote(request.id, button));
    board.append(item);
  }
}

function renderReview(requests) {
  const existing = new Map(Array.from(reviewList.children, card => [card.id, card]));
  const cards = [];
  for (const request of requests) {
    if (existing.has(request.id)) {
      cards.push(existing.get(request.id));
      continue;
    }
    const card = get('review-template').content.firstElementChild.cloneNode(true);
    card.id = request.id;
    const form = card.querySelector('form');
    form.elements.title.value = request.title;
    form.elements.details.value = request.details;
    form.addEventListener('submit', event => {
      event.preventDefault();
      decide(request.id, card, 'approve', { ...Object.fromEntries(new FormData(form)) });
    });
    card.querySelector('[data-reject]').addEventListener('click', () => decide(request.id, card, 'reject'));
    cards.push(card);
  }
  reviewList.replaceChildren(...cards);
  if (!requests.length) message(reviewStatus, 'No requests are waiting for review.');
}

async function decide(id, card, action, idea = {}) {
  if (activeReview) return;
  activeReview = true;
  const buttons = card.querySelectorAll('button');
  buttons.forEach(button => { button.disabled = true; });
  try {
    const output = await api({ ...idea, id, action });
    renderReview(output.requests);
    const results = {
      approve: 'Request published.',
      reject: 'Request rejected.',
    };
    const result = results[action];
    message(reviewStatus, reviewList.childElementCount ? result : result + ' No requests are waiting for review.');
    reviewStatus.tabIndex = -1;
    reviewStatus.focus();
  } catch (error) {
    message(reviewStatus, error.message, true);
    if (error.status === 401 || error.status === 403) {
      signedIn = error.status === 403;
      clearReview();
      reviewAccount.textContent = signedIn ? 'Sign out' : 'Sign in';
    }
  } finally {
    activeReview = false;
    buttons.forEach(button => { button.disabled = false; });
  }
}

async function refresh() {
  const version = ++refreshVersion;
  const status = reviewing ? reviewStatus : boardStatus;
  message(status, reviewing ? 'Loading review queue…' : 'Loading requests…');
  try {
    const output = await api();
    if (version !== refreshVersion) return;
    message(status);
    if (reviewing) {
      signedIn = true;
      reviewAccount.textContent = 'Sign out';
      reviewAccount.hidden = false;
      renderReview(output.requests);
    } else {
      render(output);
    }
  } catch (error) {
    if (version !== refreshVersion) return;
    if (reviewing) {
      signedIn = error.status === 403;
      clearReview();
      reviewAccount.textContent = signedIn ? 'Sign out' : 'Sign in';
      reviewAccount.hidden = false;
    } else {
      accountStatus.textContent = 'Account status is unavailable.';
    }
    message(status, error.message, error.status !== 401);
  }
}

async function vote(id, trigger) {
  if (!signedIn) return openAuth();
  if (voting) return;
  voting = true;
  trigger.disabled = true;
  message(boardStatus);
  try {
    ++refreshVersion;
    render(await api({ action: 'vote', id }));
    boardStatus.tabIndex = -1;
    message(boardStatus, 'Vote recorded.');
    boardStatus.focus();
  } catch (error) {
    trigger.disabled = false;
    if (error.status === 401) openAuth();
    message(boardStatus, error.message, true);
  } finally {
    voting = false;
  }
}

const authModes = {
  login: ['Sign in', 'Sign in with a verified email account to vote and submit requests.', 'Sign in'],
  signup: ['Create an account', 'Verify your email to join the feedback board. Your email stays off the board.', 'Create account'],
  forgot: ['Reset your password', 'Enter the email associated with your feedback account.', 'Send reset email'],
  reset: ['Choose a new password', 'Enter a new password for your Waterline feedback account.', 'Save password'],
};

function setMode(next) {
  mode = next;
  const [title, description, label] = authModes[mode];
  get('auth-title').textContent = title;
  get('auth-description').textContent = description;
  authSubmit.textContent = label;
  email.disabled = mode === 'reset';
  get('email-field').hidden = email.disabled;
  password.disabled = mode === 'forgot';
  get('password-field').hidden = password.disabled;
  password.value = '';
  password.minLength = mode === 'login' ? 1 : 8;
  password.autocomplete = mode === 'login' ? 'current-password' : 'new-password';
  get('auth-switch').hidden = mode === 'reset';
  get('auth-switch').textContent = mode === 'login' ? 'Create an account' : 'Back to sign in';
  get('auth-forgot').hidden = mode !== 'login';
  message(authStatus);
}

function openAuth(next = 'login') {
  setMode(next);
  if (!dialog.open) dialog.showModal();
  (email.disabled ? password : email).focus();
}

get('auth-close').addEventListener('click', () => dialog.close());
dialog.addEventListener('close', () => {
  password.value = '';
});
get('auth-switch').addEventListener('click', () => openAuth(mode === 'login' ? 'signup' : 'login'));
get('auth-forgot').addEventListener('click', () => openAuth('forgot'));
async function accountClick(event) {
  if (!signedIn) return openAuth();
  if (activeReview) return;
  const trigger = event.currentTarget;
  trigger.disabled = true;
  try {
    await logout();
    if (reviewing) clearReview();
    await refresh();
  } catch {
    message(reviewing ? reviewStatus : boardStatus, 'Couldn’t sign out. Try again.', true);
  } finally {
    trigger.disabled = false;
  }
}

accountAction.addEventListener('click', accountClick);
reviewAccount.addEventListener('click', accountClick);

authForm.addEventListener('submit', async event => {
  event.preventDefault();
  message(authStatus);
  authSubmit.disabled = true;
  const submittedMode = mode;
  try {
    const address = email.value.trim().toLowerCase();
    if (submittedMode === 'signup') {
      await signup(address, password.value);
      setMode('login');
      message(authStatus, 'Check your email for a confirmation link.');
    } else if (submittedMode === 'forgot') {
      await requestPasswordRecovery(address);
      message(authStatus, 'If this email has an account, you’ll receive a reset link.');
    } else {
      if (submittedMode === 'reset') await updateUser({ password: password.value });
      else await login(address, password.value);
      dialog.close();
      await refresh();
    }
  } catch {
    const errors = {
      login: 'Couldn’t sign in. Check your email and password, and confirm your email if you just signed up.',
      signup: 'Couldn’t create an account. If you already registered, try signing in or resetting your password.',
      forgot: 'Couldn’t request a reset link. Try again in a moment.',
      reset: 'Couldn’t save your new password. Try a new password or request another reset link.',
    };
    message(authStatus, errors[submittedMode], true);
  } finally {
    authSubmit.disabled = false;
  }
});

get('idea-open').addEventListener('click', () => ideaDialog.showModal());
get('idea-close').addEventListener('click', () => ideaDialog.close());

ideaForm.addEventListener('submit', async event => {
  event.preventDefault();
  if (!signedIn) return openAuth();
  const submit = ideaForm.querySelector('button[type=submit]');
  const idea = Object.fromEntries(new FormData(ideaForm));
  submit.disabled = true;
  message(ideaStatus);
  try {
    await api({ ...idea, action: 'suggest' });
    ideaForm.reset();
    message(ideaStatus, 'Request received. It’ll stay private until approved.');
  } catch (error) {
    if (error.status === 401) openAuth();
    message(ideaStatus, error.message, true);
  } finally {
    submit.disabled = false;
  }
});

async function start() {
  if (reviewing) {
    document.title = 'Review feature requests · Waterline';
    get('public-site').hidden = true;
    get('site-footer').hidden = true;
    get('site-nav').hidden = true;
    get('review-board').hidden = false;
  }
  let callback;
  try {
    callback = await handleAuthCallback();
  } catch {
    openAuth();
    message(authStatus, 'This link could not be verified. Sign in or request a new link.', true);
  }
  if (callback?.type === 'recovery') openAuth('reset');
  await refresh();
  if (callback && !reviewing) get('feedback').scrollIntoView();
}

start();
