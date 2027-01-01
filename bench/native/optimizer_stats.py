"""Wall-clock sample summaries for opt-in measurements only."""
from functools import lru_cache
from math import isfinite
from random import Random
from statistics import median


def schedule(builds, rounds, seed=443):
    """One warm-up row followed by reproducible paired rounds.

    For n >= 3 a full cycle of n*(n-1) rows balances each position,
    within-row transitions and transitions BETWEEN rounds, including the
    warm-up boundary. Short runs still balance positions every n rows.
    """
    names = list(builds)
    n = len(names)
    if n < 2 or len(set(names)) != n or rounds < 1 or rounds % n:
        raise ValueError("expected distinct builds and complete rotations")
    if n == 2:
        return [names[::-1] if i % 2 else names[:] for i in range(-1, rounds)]
    row = [(i+1)//2 if i % 2 else -(i//2) for i in range(n)]
    if rounds % (n * (n-1)):
        return [[names[(i + (k if i//n % 2 == 0 else -k)) % n] for k in row]
                for i in range(-1, rounds)]
    # The Williams rows balance the neighbours within a round. Treat
    # each possible last build as a vertex. For each different first
    # build, map the transition to a row starting there. In the odd
    # case use both orientations equally. Every vertex has degree n-1
    # in each direction. An Euler tour visits each transition once.
    rng = Random(seed)
    orders = []
    for _ in range(rounds // (n * (n-1))):
        edges = [[] for _ in names]
        for prev, choices in enumerate(edges):
            for diff in range(1, n):
                sign = -1 if n % 2 and diff <= n//2 else 1
                choices.append([(prev + diff + sign*k) % n for k in row])
            rng.shuffle(choices)
        stack, tour = [[0]], []
        while stack:
            choices = edges[stack[-1][-1]]
            if choices:
                stack.append(choices.pop())
            else:
                tour.append(stack.pop())
        orders.extend([names[i] for i in ids] for ids in tour[-2::-1])
    return [orders[-1], *orders]


def number(value):
    if type(value) not in (int, float) or not isfinite(value) or value < 0:
        raise ValueError("expected a finite nonnegative duration")
    return value


def samples(values, length):
    if not isinstance(values, list) or not length or len(values) != length:
        raise ValueError("missing or mismatched samples")
    return [number(x) for x in values]


def quantile(sorted_values, fraction):
    index = fraction * (len(sorted_values) - 1)
    pos = int(index)
    low = sorted_values[pos]
    return low + (index-pos)*(sorted_values[min(pos+1, len(sorted_values)-1)] - low)


def describe(values):
    values = samples(values, len(values))
    return dict(first=values[0], median=median(values), p95=quantile(sorted(values), .95),
                maximum=max(values), count=len(values))


def indices(length, seed, draws):
    rng = Random(seed)
    for _ in range(draws):
        yield [rng.randrange(length) for i in range(length)]


@lru_cache(maxsize=3)
def small_schedule(length, seed, draws):
    return tuple(indices(length, seed, draws))


def paired(control, candidate, *, seed=443, draws=10000):
    """Resample paired round numbers. Never take the median of the ratios."""
    old, new = describe(control), describe(candidate)
    if len(control) != len(candidate) or min(control) <= 0 or draws < 1:
        raise ValueError("expected paired positive reference samples")
    schedule = (small_schedule if len(control)*draws <= 640000 else indices)
    ratios = sorted(median([candidate[i] for i in row]) / median([control[i] for i in row])
                    for row in schedule(len(control), seed, draws))
    return dict(control=old, candidate=new, ratio=new["median"]/old["median"],
                wins=sum(n < o for o, n in zip(control, candidate)),
                ci95=[quantile(ratios, .025), quantile(ratios, .975)],
                draws=draws, seed=seed)
