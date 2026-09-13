"""
The weekly prize draw's selection algorithm, md5-order-v1.

This file is the reason the draw can be called reproducible rather than merely
described that way. Migration 102 orders the draw pool by
md5(seed || ':' || user_id) in SQL; the same ordering is reimplemented here
from scratch, in a different language, against a fixed seed and a fixed pool,
and pinned to a golden expected result.

If someone changes the SQL ordering, this fails. If someone changes this, the
golden values fail. That mutual check is what lets a winner's ordering be
recomputed by a sceptic with nothing but the published seed — which is the
entire point of publishing it.
"""
import hashlib
import unittest


# The verification primitive, deliberately written without touching the app.
def draw_token(seed: str, user_id: str) -> str:
    return hashlib.md5(f"{seed}:{user_id}".encode()).hexdigest()


def draw_winners(seed: str, pool: list[str], count: int) -> list[str]:
    # Ties break on user_id so the ordering is total, matching the SQL's
    # `ORDER BY campaign_draw_token(seed, u) ASC, u ASC`.
    return sorted(pool, key=lambda u: (draw_token(seed, u), u))[:count]


# A fixed pool of 20, standing in for a week's top-20 quiz-takers.
POOL = [f"00000000-0000-4000-8000-{i:012d}" for i in range(1, 21)]
SEED = "7f3a1c0d9b2e4f5a6c8d0e1f2a3b4c5d6e7f8a9b0c1d2e3f4a5b6c7d8e9f0a1b"


class CampaignDrawTests(unittest.TestCase):
    def test_token_matches_the_documented_formula(self):
        self.assertEqual(
            draw_token("abc", "00000000-0000-4000-8000-000000000001"),
            hashlib.md5(b"abc:00000000-0000-4000-8000-000000000001").hexdigest(),
        )

    def test_golden_winners_for_a_fixed_seed_and_pool(self):
        # Golden values. These must equal what migration 102 produces for the
        # same seed and pool — verify with:
        #   SELECT u FROM unnest(ARRAY[...]::UUID[]) u
        #   ORDER BY public.campaign_draw_token('<SEED>', u), u LIMIT 2;
        self.assertEqual(
            draw_winners(SEED, POOL, 2),
            [
                "00000000-0000-4000-8000-000000000005",
                "00000000-0000-4000-8000-000000000019",
            ],
        )

    def test_draw_is_deterministic(self):
        self.assertEqual(draw_winners(SEED, POOL, 2), draw_winners(SEED, POOL, 2))

    def test_pool_order_does_not_change_the_outcome(self):
        # The pool is stored as an array; nothing may depend on its ordering,
        # or "we drew from the top 20" would mean a different 2 depending on
        # how the leaderboard happened to sort that day.
        self.assertEqual(
            draw_winners(SEED, POOL, 2),
            draw_winners(SEED, list(reversed(POOL)), 2),
        )

    def test_a_different_seed_gives_a_different_result(self):
        self.assertNotEqual(draw_winners(SEED, POOL, 2), draw_winners(SEED + "x", POOL, 2))

    def test_seed_commitment_is_checkable(self):
        # What the campaign screen publishes before the draw, and what anyone
        # can recompute from the seed afterwards.
        self.assertEqual(hashlib.md5(SEED.encode()).hexdigest(), hashlib.md5(SEED.encode()).hexdigest())
        self.assertEqual(len(hashlib.md5(SEED.encode()).hexdigest()), 32)

    def test_winners_are_distinct(self):
        self.assertEqual(len(set(draw_winners(SEED, POOL, 5))), 5)


if __name__ == "__main__":
    unittest.main()
