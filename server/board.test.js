import assert from 'node:assert/strict';
import test from 'node:test';
import { addVote, pendingRequests, publicRequests, queueRequest, readBoard, reviewRequest, validateIdea } from './board.js';

function store() {
  let data;
  let version = 0;
  return {
    async get() { return structuredClone(data); },
    async getWithMetadata() { return version ? { data: structuredClone(data), etag: String(version) } : null; },
    async setJSON(key, next, condition) {
      const modified = version ? condition.onlyIfMatch === String(version) : condition.onlyIfNew === true;
      if (modified) {
        data = structuredClone(next);
        version++;
      }
      return { modified };
    },
  };
}

const idea = { title: 'Planting plans', details: 'Save planting plans for each season.' };

test('suggestions stay private, require approval for voting, and can be rejected', async () => {
  const board = store();
  await queueRequest(board, 'one', idea, '2026-12-01');
  await queueRequest(board, 'two', idea, '2026-12-02');
  let items = await readBoard(board);
  assert.deepEqual(publicRequests(items, null), []);
  assert.deepEqual(pendingRequests(items).map(({ id }) => id), ['one', 'two']);
  await assert.rejects(addVote(board, 'one', 'voter'), { status: 404 });
  await reviewRequest(board, 'one', { ...idea, title: 'Seasonal planting plans' });
  await reviewRequest(board, 'two', null);
  await assert.rejects(reviewRequest(board, 'two', idea), { status: 409 });
  items = await readBoard(board);
  assert.deepEqual(pendingRequests(items), []);
  assert.deepEqual(publicRequests(items, null).map(({ title }) => title), ['Seasonal planting plans']);
});

test('concurrent votes count once per account and sort requests by popularity', async () => {
  const board = store();
  await queueRequest(board, 'one', idea, '2026-12-01');
  await queueRequest(board, 'two', idea, '2026-12-02');
  await reviewRequest(board, 'one', idea);
  await reviewRequest(board, 'two', idea);
  await Promise.all(['alice', 'alice', 'bob'].map((voter) => addVote(board, 'two', voter)));
  const ranked = publicRequests(await readBoard(board), 'alice');
  assert.deepEqual(ranked.map(({ id, votes, voted }) => [id, votes, voted]), [['two', 2, true], ['one', 0, false]]);
  assert.equal(Object.hasOwn(ranked[0], 'voters'), false);
});

test('invalid ideas are rejected at the server', () => {
  assert.throws(() => validateIdea({ title: '   ', details: idea.details }), { status: 400 });
  assert.throws(() => validateIdea({ title: idea.title, details: 'x'.repeat(701) }), { status: 400 });
  assert.deepEqual(validateIdea({ title: ' Planting  plans ', details: idea.details }), idea);
});
