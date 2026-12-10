import { createHash, randomUUID } from 'node:crypto';
import { getStore } from '@netlify/blobs';
import { admin, getUser, verifyRequestOrigin } from '@netlify/identity';
import {
  addVote, BoardError, pendingRequests, publicRequests, queueRequest, readBoard, reviewRequest, validateIdea,
} from '../../server/board.js';

export const config = { path: '/api/feedback' };

const validId = /^[\da-f]{8}(?:-[\da-f]{4}){3}-[\da-f]{12}$/;
const json = (value, status = 200) => Response.json(value, {
  status,
  headers: { 'Cache-Control': 'private, no-store' },
});

function openBoard(context) {
  const { deploy } = context;
  const name = deploy.context === 'production' ? 'waterline-feedback' :
    'waterline-feedback-preview-' + createHash('sha256').update(deploy.id).digest('hex').slice(0, 20);
  return getStore({ name, consistency: 'strong' });
}

async function verifiedAccount() {
  const session = await getUser();
  if (!session?.id) return null;
  if (session.confirmedAt && session.email) return session;
  const profile = await admin.getUser(session.id);
  if (profile?.id !== session.id || !profile.confirmedAt || !profile.email) return null;
  return profile;
}

async function parseBody(request) {
  if (request.headers.get('content-type')?.split(';')[0].trim() !== 'application/json') {
    throw new BoardError('Invalid request format.', 415);
  }
  const text = await request.text();
  if (text.length > 5000) throw new BoardError('Your request is too long.', 413);
  try {
    return JSON.parse(text);
  } catch {
    throw new BoardError('Invalid request format.', 400);
  }
}

export default async function feedback(request, context) {
  try {
    if (request.method !== 'GET' && request.method !== 'POST') {
      return json({ error: 'Method unavailable.' }, 405);
    }
    if (request.method === 'POST') {
      try {
        verifyRequestOrigin(request);
      } catch {
        return json({ error: 'Refresh the page and try again.' }, 403);
      }
    }

    const account = await verifiedAccount();
    const reviewer = Netlify.env.get('WATERLINE_REVIEWER_EMAIL')?.trim().toLowerCase();
    const canReview = Boolean(account && reviewer && account.email.toLowerCase() === reviewer);
    const voter = account ? createHash('sha256').update(account.id).digest('hex') : null;
    const board = openBoard(context);
    const publicBoard = (items) => json({ signedIn: Boolean(account), canReview, requests: publicRequests(items, voter) });

    if (request.method === 'GET') {
      if (new URL(request.url).searchParams.get('review') === '1') {
        if (!account) return json({ error: 'Sign in to review requests.' }, 401);
        if (!canReview) return json({ error: 'This account cannot review requests.' }, 403);
        return json({ requests: pendingRequests(await readBoard(board)) });
      }
      return publicBoard(await readBoard(board));
    }

    if (!account) return json({ error: 'Sign in with a verified email to continue.' }, 401);
    const body = await parseBody(request);
    if (body?.action === 'suggest') {
      await queueRequest(board, randomUUID(), validateIdea(body), new Date().toISOString());
      return json({ received: true }, 202);
    }
    if (typeof body?.id !== 'string' || !validId.test(body.id)) {
      return json({ error: 'Invalid request.' }, 400);
    }
    if (body.action === 'vote') return publicBoard(await addVote(board, body.id, voter));
    if (body.action === 'approve' || body.action === 'reject') {
      if (!canReview) return json({ error: 'This account cannot review requests.' }, 403);
      const idea = body.action === 'approve' ? validateIdea(body) : null;
      return json({ requests: pendingRequests(await reviewRequest(board, body.id, idea)) });
    }
    return json({ error: 'Invalid action.' }, 400);
  } catch (error) {
    if (error instanceof BoardError) return json({ error: error.message }, error.status);
    console.error('Garden feedback request failed', error.name);
    return json({ error: 'Feedback is temporarily unavailable. Please try again.' }, 503);
  }
}
