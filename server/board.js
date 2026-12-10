export class BoardError extends Error {
  constructor(message, status) {
    super(message);
    this.status = status;
  }
}

export function validateIdea(input) {
  const title = typeof input?.title === 'string' ? input.title.trim().replace(/\s+/g, ' ') : '';
  const details = typeof input?.details === 'string' ? input.details.trim() : '';
  if (title.length < 5 || title.length > 80 || details.length < 15 || details.length > 700) {
    throw new BoardError('Enter a title of 5–80 characters and details of 15–700 characters.', 400);
  }
  return { title, details };
}

const key = 'requests';

export async function readBoard(store) {
  return (await store.get(key, { type: 'json' })) ?? [];
}

export async function updateBoard(store, change) {
  for (let attempt = 0; attempt < 10; attempt++) {
    const entry = await store.getWithMetadata(key, { type: 'json' });
    const items = entry?.data ?? [];
    const next = change(items);
    if (next === items) return items;
    const condition = entry ? { onlyIfMatch: entry.etag } : { onlyIfNew: true };
    const result = await store.setJSON(key, next, condition);
    if (result.modified) return next;
  }
  throw new BoardError('The board is busy. Try again in a moment.', 409);
}

const view = ({ id, title, details, createdAt }) => ({ id, title, details, createdAt });
const chronological = (a, b) => a.createdAt.localeCompare(b.createdAt) || a.id.localeCompare(b.id);

export function publicRequests(items, voter) {
  return items.filter((item) => item.status === 'published').map((item) => ({
    ...view(item),
    votes: item.voters.length,
    voted: voter !== null && item.voters.includes(voter),
  })).sort((a, b) => b.votes - a.votes || chronological(a, b));
}

export function pendingRequests(items) {
  return items.filter((item) => item.status === 'pending').map(view).sort(chronological);
}

export function queueRequest(store, id, idea, createdAt) {
  return updateBoard(store, (items) => [
    ...items, { id, ...idea, createdAt, status: 'pending', voters: [] },
  ]);
}

export function addVote(store, id, voter) {
  return updateBoard(store, (items) => {
    const target = items.find((item) => item.id === id && item.status === 'published');
    if (!target) throw new BoardError('This request could not be found.', 404);
    if (target.voters.includes(voter)) return items;
    return items.map((item) => item === target ? { ...item, voters: [...item.voters, voter] } : item);
  });
}

export function reviewRequest(store, id, approvedIdea) {
  return updateBoard(store, (items) => {
    const target = items.find((item) => item.id === id && item.status === 'pending');
    if (!target) throw new BoardError('This request is no longer awaiting review.', 409);
    if (!approvedIdea) return items.filter((item) => item !== target);
    return items.map((item) => item === target ? { ...item, ...approvedIdea, status: 'published' } : item);
  });
}
