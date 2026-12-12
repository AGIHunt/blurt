"""Greedy decoding that checks a draft instead of writing every token (docs/design/dictation.md §Drafted decoding).

Polish mostly copies its input and adds marks; a dictation window heard again mostly says what its pieces said. So the
text already at hand is a draft: a forward pass gets the last token and the next few of the draft, and every one the
model would have written itself is taken from that one pass. Nothing is guessed: each token is the model's own greedy
choice, the draft only decides how many of them one pass yields. A wrong draft costs a pass that yields one token, as
before.

Pure: the model is three callables, so tests run without MLX."""

from __future__ import annotations

from collections.abc import Callable

MAX_DRAFT = 16       # tokens checked in one pass at most
MIN_DRAFT = 4
AHEAD = 12           # how far past the last match a token is looked for (dropped fillers, a split word)


class Draft:
    """Where the answer is in the draft, and what to check next."""

    def __init__(self, tokens: list[int], size: int = 8):
        self.tokens, self.at, self.size, self.last = list(tokens), 0, size, None

    def saw(self, token: int) -> None:
        """The answer's next token: the draft goes on after it; one it doesn't have (an added comma) leaves it. An
        answer that went on elsewhere (the second part of a window cut in two) is found again by two tokens in a row."""
        last, self.last = self.last, token
        t = self.tokens
        for i in range(self.at, min(len(t), self.at + AHEAD)):
            if t[i] == token:
                self.at = i + 1
                return
        for i in (*range(self.at + AHEAD, len(t)), *range(1, self.at)):
            if t[i] == token and t[i - 1] == last:
                self.at = i + 1
                return

    def next(self, room: int) -> list[int]:
        return self.tokens[self.at:self.at + max(0, min(self.size, room))]

    def result(self, taken: int, offered: int) -> None:
        """Longer drafts while they hold, shorter after a miss."""
        self.size = min(MAX_DRAFT, self.size * 2) if taken == offered else max(MIN_DRAFT, min(MAX_DRAFT, taken + MIN_DRAFT))


def decode(first: int, draft: list[int] | Draft, step: Callable[[list[int]], list[int]], drop: Callable[[int], None],
           eos: set[int], limit: int, stop: Callable[[list[int]], bool] | None = None) -> tuple[list[int], dict]:
    """The greedy answer from its `first` token on. A `Draft` object goes on where the last answer left it (the parts
    of one window, decoded one after the other). `step(tokens)` runs the model on them and gives its choice after each;
    `drop(n)` takes the last n tokens out of its cache; `stop(answer)` is asked before each pass (it may raise).
    → (tokens without the end mark, {"passes", "drafted", "taken"})."""
    out: list[int] = []
    d = draft if isinstance(draft, Draft) else Draft(draft)
    stats = {"passes": 0, "drafted": 0, "taken": 0}
    token = first
    while token not in eos and len(out) < limit:
        out.append(token)
        d.saw(token)
        if len(out) >= limit or (stop and stop(out)):
            break
        offer = d.next(limit - len(out))
        said = step([token, *offer])
        taken = 0
        while taken < len(offer) and said[taken] == offer[taken] and offer[taken] not in eos:
            out.append(offer[taken])
            d.saw(offer[taken])
            taken += 1
        if taken < len(offer):
            drop(len(offer) - taken)
        if offer:
            d.result(taken, len(offer))
        stats["passes"] += 1
        stats["drafted"] += len(offer)
        stats["taken"] += taken
        token = said[taken]
    return out, stats
