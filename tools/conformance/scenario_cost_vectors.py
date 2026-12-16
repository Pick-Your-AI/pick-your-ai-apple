#!/usr/bin/env python3
"""Independent reference for Apple #77 usage scenario cost vectors.

Usage:
  python tools/conformance/scenario_cost_vectors.py --check   # compare with the fixture
  python tools/conformance/scenario_cost_vectors.py --write   # regenerate the fixture

This is a second implementation of the Swift ScenarioCostEstimate arithmetic,
written with Python's decimal module. Swift's UsageScenarioCostTests replay the
same fixture, so both implementations must agree on every priced line, rounded
amount, uncovered line, coverage label and budget verdict. All rates are
synthetic and labelled as such; none is a live price or a vendor quote.
"""
import argparse
import copy
import datetime as dt
from decimal import Decimal, ROUND_DOWN, ROUND_HALF_EVEN, ROUND_HALF_UP, ROUND_UP, localcontext
import json
from pathlib import Path
import sys

REPOSITORY = Path(__file__).resolve().parents[2]
FIXTURE = REPOSITORY / 'Packages/PlannerCore/Tests/PlannerCoreTests/Fixtures/scenario-cost-vectors.json'

MODES = {'half_even': ROUND_HALF_EVEN, 'half_up': ROUND_HALF_UP, 'up': ROUND_UP, 'down': ROUND_DOWN}
TOKEN_METERS = {'input_tokens_1m', 'output_tokens_1m', 'cached_input_tokens_1m', 'embedding_tokens_1m'}
UNSUPPORTED_METERS = {'seat_month', 'license_month', 'one_time'}
UNITS = {
    'request': {'requests': 0}, 'gpu_hour': {'gpu_hours': 0}, 'cpu_hour': {'cpu_hours': 0},
    'storage_gb_month': {'gb_months': 0}, 'vector_gb_month': {'gb_months': 0}, 'agent_run': {'agent_runs': 0},
    **{meter: {'tokens': 6, 'million_tokens': 0} for meter in TOKEN_METERS},
}
NO_PER_DAY = {'storage_gb_month', 'vector_gb_month'}


class ScenarioError(Exception):
    pass


def canonical(value):
    text = format(value, 'f')
    if '.' in text:
        text = text.rstrip('0').rstrip('.')
    return text


def fixed(value, scale):
    return format(value, 'f') if scale else format(value, 'f').split('.')[0]


def fraction_digits(value):
    text = canonical(value)
    return len(text.split('.')[1]) if '.' in text else 0


def instant(text):
    return dt.datetime.fromisoformat(text.replace('Z', '+00:00').replace('z', '+00:00'))


def calculate(case):
    pricebook, scenario, rounding = case['pricebook'], case['scenario'], case['rounding']
    if not 0 <= rounding['scale'] <= 12:
        raise ScenarioError('invalid_rounding_scale')
    seen = set()
    for line in scenario['lines']:
        if line['id'] in seen:
            raise ScenarioError('duplicate_line_id')
        seen.add(line['id'])
        if line['meter'] in UNSUPPORTED_METERS:
            continue
        if line['unit'] not in UNITS[line['meter']]:
            raise ScenarioError('unit_does_not_match_meter')
        if line['basis'] == 'per_day' and line['meter'] in NO_PER_DAY:
            raise ScenarioError('per_day_basis_not_supported')
    if scenario['pricebook_id'] != pricebook['id']:
        raise ScenarioError('pricebook_mismatch')

    evaluated = instant(scenario['evaluated_at'])
    quantum = Decimal(1).scaleb(-rounding['scale'])
    priced, uncovered = [], []
    with localcontext() as context:
        context.prec = 400
        for line in scenario['lines']:
            def leave(reason):
                uncovered.append({'id': line['id'], 'selection_id': line['selection_id'], 'reason': reason})
            if line['meter'] in UNSUPPORTED_METERS:
                leave('unsupported_meter'); continue
            matches = [rate for rate in pricebook['rates'] if rate['id'] == line['price_rate_id']]
            if line['price_rate_id'] is None or not matches:
                leave('missing_rate'); continue
            if len(matches) > 1:
                leave('ambiguous_rate'); continue
            rate = matches[0]
            if rate['meter'] != line['meter']:
                leave('rate_meter_mismatch'); continue
            if rate['unit_price']['currency'] != scenario['currency']:
                leave('currency_mismatch'); continue
            if scenario.get('region') is not None and rate.get('region') is not None and rate['region'] != scenario['region']:
                leave('region_mismatch'); continue
            if evaluated < instant(rate['valid_from']):
                leave('rate_not_yet_valid'); continue
            if rate.get('valid_until') is not None and not evaluated < instant(rate['valid_until']):
                leave('rate_expired'); continue

            quantity = Decimal(line['quantity']).scaleb(-UNITS[line['meter']][line['unit']])
            derivation = []
            if line['basis'] == 'per_day':
                quantity *= scenario['period_days']
                derivation.append(f"{line['quantity']} {line['unit']} per day x {scenario['period_days']} days = {canonical(quantity)} {line['meter']}")
            elif UNITS[line['meter']][line['unit']]:
                derivation.append(f"{line['quantity']} {line['unit']} = {canonical(quantity)} {line['meter']}")
            if fraction_digits(quantity) > 12:
                raise ScenarioError('quantity_not_representable')
            price = rate['unit_price']['amount']
            exact = quantity * Decimal(price)
            amount = exact.quantize(quantum, rounding=MODES[rounding['mode']])
            currency = scenario['currency']
            derivation.append(f"{canonical(quantity)} x {price} {currency} = {canonical(exact)} {currency}")
            derivation.append(f"{rounding['mode']} to {rounding['scale']} decimal places = {fixed(amount, rounding['scale'])} {currency}")
            priced.append({
                'id': line['id'], 'selection_id': line['selection_id'], 'price_rate_id': rate['id'],
                'meter': line['meter'], 'quantity': canonical(quantity), 'unit_price': price,
                'exact_amount': canonical(exact), 'amount': fixed(amount, rounding['scale']),
                'assumptions': line['assumptions'], 'derivation': derivation,
                'rate_conditions': rate.get('conditions') or [],
            })
        subtotal = None
        if priced:
            subtotal = fixed(sum((Decimal(line['amount']) for line in priced), Decimal(0)).quantize(quantum), rounding['scale'])

    if priced and not uncovered and not scenario['unpriced_selection_ids']:
        coverage = 'complete'
    elif priced:
        coverage = 'partial'
    else:
        coverage = 'unknown'
    unpriced = []
    for selection in scenario['unpriced_selection_ids'] + [line['selection_id'] for line in uncovered]:
        if selection not in unpriced:
            unpriced.append(selection)
    meters = []
    for line in scenario['lines']:
        if line['meter'] in UNSUPPORTED_METERS and line['meter'] not in meters:
            meters.append(line['meter'])
    reasons = {line['reason'] for line in uncovered}
    applicability = 'expired' if 'rate_expired' in reasons else 'unknown' if 'rate_not_yet_valid' in reasons else 'current'
    total = subtotal if coverage == 'complete' else None

    budgets = []
    for limit in case.get('budget_limits', []):
        budgets.append({'limit': limit, 'assessment': assess(scenario, coverage, total, unpriced, meters, applicability, limit)})
    return {
        'priced': priced, 'uncovered': uncovered, 'coverage': coverage, 'covered_subtotal': subtotal,
        'total': total, 'unpriced_selection_ids': unpriced, 'unsupported_meters': meters,
        'rate_applicability': applicability, 'budgets': budgets,
    }


def assess(scenario, coverage, total, unpriced, meters, applicability, limit):
    """Replicates PlannerCore CostSummary.assessMonthlyBudget for the current build."""
    if scenario['period_days'] != 30:
        return 'unknown:unsupportedPeriod'
    if applicability == 'expired':
        return 'unknown:expiredRates'
    if applicability == 'unknown':
        return 'unknown:unverifiedRates'
    if coverage != 'complete':
        return 'unknown:incompleteCoverage'
    if unpriced:
        return 'unknown:unpricedSelections'
    if meters:
        return 'unknown:unsupportedMeters'
    if total is None:
        return 'unknown:missingTotal'
    return 'satisfied' if Decimal(total) <= Decimal(limit) else 'exceeded'


def rate(rate_id, meter, price, **extra):
    value = {
        'id': rate_id, 'catalog_item_id': 'cat.' + rate_id.split('.', 1)[1], 'catalog_item_version': 'synthetic-77',
        'meter': meter, 'region': 'region-a', 'unit_price': {'amount': price, 'currency': 'USD'},
        'valid_from': '2026-11-01T00:00:00Z',
        'provenance': {'checked_at': '2026-11-01T00:00:00Z', 'verification_status': 'estimated',
                       'notes': 'Synthetic scenario rate for #77 vectors, NOT a live price.'},
        'price_type': 'estimate',
    }
    value.update(extra)
    return {key: item for key, item in value.items() if item is not None}


def pricebook(*rates):
    return {'schema_version': '1.0.0', 'id': 'prices.scenario.77', 'revision': 1,
            'captured_at': '2026-11-01T00:00:00Z', 'rates': list(rates)}


def line(line_id, selection, rate_id, meter, quantity, unit, basis='scenario_period', assumptions=None):
    return {'id': line_id, 'selection_id': selection, 'price_rate_id': rate_id, 'meter': meter,
            'quantity': quantity, 'unit': unit, 'basis': basis,
            'assumptions': assumptions if assumptions is not None else ['Synthetic usage for #77 vectors.']}


def scenario(*lines, period=30, region='region-a', evaluated='2026-12-01T00:00:00Z', unpriced=None, book='prices.scenario.77'):
    value = {'id': 'scenario.77', 'build_id': 'build.scenario.77', 'build_revision': 3, 'pricebook_id': book,
             'period_days': period, 'currency': 'USD', 'evaluated_at': evaluated,
             'lines': list(lines), 'unpriced_selection_ids': unpriced or []}
    if region is not None:
        value['region'] = region
    return value


def canonical_example():
    """The frozen research example pricebook and its cost-estimate example."""
    book = json.loads((REPOSITORY / 'Packages/PlannerCore/Tests/PlannerCoreTests/Fixtures/pricebook.json').read_text())
    lines = [
        line('line.compute_profile.fixture', 'sel_compute_profile', 'rate.compute_profile.fixture', 'gpu_hour',
             '24', 'gpu_hours', 'per_day', ['FIXTURE ONLY: usage and pricing are illustrative.']),
        line('line.storage.fixture', 'sel_storage', 'rate.storage.fixture', 'storage_gb_month',
             '50', 'gb_months', assumptions=['FIXTURE ONLY: usage and pricing are illustrative.']),
    ]
    value = scenario(*lines, region='us-east-fixture', evaluated='2026-10-16T09:00:00Z', book='prices.fixture.1')
    value.update({'id': 'scenario.fixture.1', 'build_id': 'build.fixture.1', 'build_revision': 1})
    return book, value


def cases():
    tokens = pricebook(
        rate('rate.input', 'input_tokens_1m', '2.50'), rate('rate.output', 'output_tokens_1m', '10.00'),
        rate('rate.cached', 'cached_input_tokens_1m', '1.25'), rate('rate.embedding', 'embedding_tokens_1m', '0.13'),
        rate('rate.request', 'request', '0.0004'), rate('rate.agent', 'agent_run', '0.015'))
    compute = pricebook(
        rate('rate.gpu', 'gpu_hour', '2.49', conditions=['Synthetic: committed-use tier.']),
        rate('rate.cpu', 'cpu_hour', '0.0425'), rate('rate.storage', 'storage_gb_month', '0.023'),
        rate('rate.vector', 'vector_gb_month', '0.25'))
    ties = pricebook(rate('rate.tie_low', 'request', '0.125'), rate('rate.tie_high', 'request', '0.135'),
                     rate('rate.above_tie', 'request', '0.1251'))
    tie_lines = [line('line.tie_low', 'sel.ties', 'rate.tie_low', 'request', '1', 'requests'),
                 line('line.tie_high', 'sel.ties', 'rate.tie_high', 'request', '1', 'requests'),
                 line('line.above_tie', 'sel.ties', 'rate.above_tie', 'request', '1', 'requests')]
    book, example = canonical_example()
    result = [
        {'name': 'canonical research example reconciles 720 GPU hours and 50 GB-months',
         'pricebook': book, 'scenario': example, 'rounding': {'scale': 2, 'mode': 'half_even'},
         'budget_limits': ['600', '578.50', '578.49']},
        {'name': 'token, request and agent inference scenario',
         'pricebook': tokens, 'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['250', '200'],
         'scenario': scenario(
             line('line.input', 'sel.model', 'rate.input', 'input_tokens_1m', '1500000', 'tokens', 'per_day'),
             line('line.output', 'sel.model', 'rate.output', 'output_tokens_1m', '250000', 'tokens', 'per_day'),
             line('line.cached', 'sel.model', 'rate.cached', 'cached_input_tokens_1m', '3', 'million_tokens'),
             line('line.embedding', 'sel.embedder', 'rate.embedding', 'embedding_tokens_1m', '12345678', 'tokens'),
             line('line.request', 'sel.gateway', 'rate.request', 'request', '1000', 'requests', 'per_day'),
             line('line.agent', 'sel.agent', 'rate.agent', 'agent_run', '333', 'agent_runs'))},
        {'name': 'training and storage scenario keeps rate conditions',
         'pricebook': compute, 'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['2000'],
         'scenario': scenario(
             line('line.training', 'sel.finetune', 'rate.gpu', 'gpu_hour', '576', 'gpu_hours',
                  assumptions=['8 GPUs for 72 hours of fine-tuning.']),
             line('line.preprocess', 'sel.finetune', 'rate.cpu', 'cpu_hour', '100', 'cpu_hours'),
             line('line.storage', 'sel.dataset', 'rate.storage', 'storage_gb_month', '2048.5', 'gb_months'),
             line('line.vector', 'sel.index', 'rate.vector', 'vector_gb_month', '10', 'gb_months'))},
    ]
    for mode in ['half_even', 'half_up', 'up', 'down']:
        result.append({'name': f'rounding ties at two places with {mode}', 'pricebook': ties,
                       'rounding': {'scale': 2, 'mode': mode}, 'scenario': scenario(*tie_lines)})
    result += [
        {'name': 'rounding to whole units', 'pricebook': ties, 'rounding': {'scale': 0, 'mode': 'half_even'},
         'scenario': scenario(line('line.tie_low', 'sel.ties', 'rate.tie_low', 'request', '20', 'requests'),
                              line('line.tie_high', 'sel.ties', 'rate.tie_high', 'request', '100', 'requests'))},
        {'name': 'rounding at twelve places keeps a 24-digit product exact first',
         'pricebook': pricebook(rate('rate.precise', 'cpu_hour', '3.000000000001')),
         'rounding': {'scale': 12, 'mode': 'half_even'},
         'scenario': scenario(line('line.precise', 'sel.precise', 'rate.precise', 'cpu_hour', '0.123456789012', 'cpu_hours'))},
        {'name': 'arbitrary integer precision never narrows',
         'pricebook': pricebook(rate('rate.request', 'request', '0.000001')),
         'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['1'],
         'scenario': scenario(line('line.huge', 'sel.gateway', 'rate.request', 'request',
                                   '123456789012345678901234567890', 'requests'))},
        {'name': 'unsupported meter stays uncovered and out of the total',
         'pricebook': pricebook(rate('rate.input', 'input_tokens_1m', '2.50'), rate('rate.seat', 'seat_month', '30')),
         'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['1000'],
         'scenario': scenario(line('line.input', 'sel.model', 'rate.input', 'input_tokens_1m', '4', 'million_tokens'),
                              line('line.seat', 'sel.workspace', 'rate.seat', 'seat_month', '5', 'requests'))},
        {'name': 'missing most expensive rate cannot satisfy a budget',
         'pricebook': compute, 'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['100'],
         'scenario': scenario(line('line.training', 'sel.finetune', None, 'gpu_hour', '576', 'gpu_hours'),
                              line('line.unknown', 'sel.other', 'rate.absent', 'cpu_hour', '1', 'cpu_hours'),
                              line('line.vector', 'sel.index', 'rate.vector', 'vector_gb_month', '10', 'gb_months'))},
        {'name': 'expired rate is uncovered and makes the budget unknown',
         'pricebook': pricebook(rate('rate.old', 'gpu_hour', '1.00', valid_until='2026-11-30T00:00:00Z'),
                                rate('rate.cpu', 'cpu_hour', '0.05')),
         'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['100'],
         'scenario': scenario(line('line.gpu', 'sel.gpu', 'rate.old', 'gpu_hour', '10', 'gpu_hours'),
                              line('line.cpu', 'sel.cpu', 'rate.cpu', 'cpu_hour', '10', 'cpu_hours'))},
        {'name': 'rate window starts inclusively and ends exclusively',
         'pricebook': pricebook(rate('rate.starts', 'cpu_hour', '0.05', valid_from='2026-12-01T00:00:00Z'),
                                rate('rate.ends', 'gpu_hour', '1.00', valid_until='2026-12-01T00:00:00Z')),
         'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['100'],
         'scenario': scenario(line('line.cpu', 'sel.cpu', 'rate.starts', 'cpu_hour', '10', 'cpu_hours'),
                              line('line.gpu', 'sel.gpu', 'rate.ends', 'gpu_hour', '10', 'gpu_hours'))},
        {'name': 'offset timestamps compare as instants',
         'pricebook': pricebook(rate('rate.later', 'cpu_hour', '0.05', valid_from='2026-12-01T05:00:00+05:00')),
         'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['100'],
         'scenario': scenario(line('line.cpu', 'sel.cpu', 'rate.later', 'cpu_hour', '10', 'cpu_hours'),
                              evaluated='2026-11-30T23:59:59Z')},
        {'name': 'rate not yet valid leaves applicability unknown',
         'pricebook': pricebook(rate('rate.future', 'cpu_hour', '0.05', valid_from='2027-01-01T00:00:00Z'),
                                rate('rate.gpu', 'gpu_hour', '1.00')),
         'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['100'],
         'scenario': scenario(line('line.cpu', 'sel.cpu', 'rate.future', 'cpu_hour', '10', 'cpu_hours'),
                              line('line.gpu', 'sel.gpu', 'rate.gpu', 'gpu_hour', '10', 'gpu_hours'))},
        {'name': 'mixed currency is never converted',
         'pricebook': pricebook(rate('rate.eur', 'cpu_hour', '0.05', unit_price={'amount': '0.05', 'currency': 'EUR'}),
                                rate('rate.gpu', 'gpu_hour', '1.00')),
         'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['100'],
         'scenario': scenario(line('line.cpu', 'sel.cpu', 'rate.eur', 'cpu_hour', '10', 'cpu_hours'),
                              line('line.gpu', 'sel.gpu', 'rate.gpu', 'gpu_hour', '10', 'gpu_hours'))},
        {'name': 'region mismatch and rate meter mismatch stay uncovered',
         'pricebook': pricebook(rate('rate.elsewhere', 'cpu_hour', '0.05', region='region-b'),
                                rate('rate.output', 'output_tokens_1m', '10.00'),
                                rate('rate.anywhere', 'gpu_hour', '1.00', region=None)),
         'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['100'],
         'scenario': scenario(line('line.cpu', 'sel.cpu', 'rate.elsewhere', 'cpu_hour', '10', 'cpu_hours'),
                              line('line.input', 'sel.model', 'rate.output', 'input_tokens_1m', '1', 'million_tokens'),
                              line('line.gpu', 'sel.gpu', 'rate.anywhere', 'gpu_hour', '10', 'gpu_hours'))},
        {'name': 'ambiguous duplicate rate id stays uncovered',
         'pricebook': pricebook(rate('rate.dup', 'cpu_hour', '0.05'), rate('rate.dup', 'cpu_hour', '0.07')),
         'rounding': {'scale': 2, 'mode': 'half_even'},
         'scenario': scenario(line('line.cpu', 'sel.cpu', 'rate.dup', 'cpu_hour', '10', 'cpu_hours'))},
        {'name': 'nothing priced has unknown coverage and no subtotal',
         'pricebook': compute, 'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['100'],
         'scenario': scenario(line('line.gpu', 'sel.gpu', None, 'gpu_hour', '10', 'gpu_hours'))},
        {'name': 'scenario-level unpriced selection makes coverage partial',
         'pricebook': compute, 'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['100'],
         'scenario': scenario(line('line.cpu', 'sel.cpu', 'rate.cpu', 'cpu_hour', '10', 'cpu_hours'),
                              unpriced=['sel.unpriced'])},
        {'name': 'non-30-day period prices lines but leaves the monthly budget unknown',
         'pricebook': compute, 'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['1000'],
         'scenario': scenario(line('line.cpu', 'sel.cpu', 'rate.cpu', 'cpu_hour', '24', 'cpu_hours', 'per_day'),
                              period=31, region=None)},
        {'name': 'zero usage prices to an explicit zero',
         'pricebook': compute, 'rounding': {'scale': 2, 'mode': 'half_even'}, 'budget_limits': ['0'],
         'scenario': scenario(line('line.cpu', 'sel.cpu', 'rate.cpu', 'cpu_hour', '0', 'cpu_hours'))},
    ]
    errors = [
        ('unit that does not measure the meter', scenario(line('line.bad', 'sel.gpu', 'rate.gpu', 'gpu_hour', '1', 'tokens'))),
        ('per-day storage', scenario(line('line.bad', 'sel.storage', 'rate.storage', 'storage_gb_month', '1', 'gb_months', 'per_day'))),
        ('quantity finer than twelve places after conversion',
         scenario(line('line.bad', 'sel.model', 'rate.input', 'input_tokens_1m', '0.0000001', 'tokens'))),
        ('duplicate line id', scenario(line('line.same', 'sel.cpu', 'rate.cpu', 'cpu_hour', '1', 'cpu_hours'),
                                       line('line.same', 'sel.gpu', 'rate.gpu', 'gpu_hour', '1', 'gpu_hours'))),
        ('pricebook identity mismatch', scenario(line('line.cpu', 'sel.cpu', 'rate.cpu', 'cpu_hour', '1', 'cpu_hours'),
                                                 book='prices.other.77')),
    ]
    merged = pricebook(*(tokens['rates'] + compute['rates']))
    for name, value in errors:
        result.append({'name': f'rejects {name}', 'pricebook': merged, 'scenario': value,
                       'rounding': {'scale': 2, 'mode': 'half_even'}})
    result.append({'name': 'rejects a rounding scale above twelve', 'pricebook': merged,
                   'rounding': {'scale': 13, 'mode': 'half_even'},
                   'scenario': scenario(line('line.cpu', 'sel.cpu', 'rate.cpu', 'cpu_hour', '1', 'cpu_hours'))})
    return result


def document():
    vectors = []
    for case in cases():
        case = copy.deepcopy(case)
        try:
            case['expected'] = calculate(case)
        except ScenarioError as error:
            case['expected_error'] = str(error)
        case.pop('budget_limits', None)
        vectors.append(case)
    return {
        'description': 'Apple #77 synthetic usage scenario cost vectors. Every rate is synthetic; '
                       'none is a live price, vendor quote or approved rounding policy.',
        'generator': 'tools/conformance/scenario_cost_vectors.py',
        'cases': vectors,
    }


def render():
    return json.dumps(document(), indent=2, sort_keys=True, ensure_ascii=True) + '\n'


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument('--check', action='store_true')
    action.add_argument('--write', action='store_true')
    args = parser.parse_args()
    text = render()
    if args.write:
        FIXTURE.write_text(text)
        print(f'Wrote {len(document()["cases"])} scenario cost vectors to {FIXTURE.relative_to(REPOSITORY)}')
        return
    if not FIXTURE.is_file() or FIXTURE.read_text() != text:
        sys.exit('FAIL: scenario-cost-vectors.json differs from the Python reference; rerun with --write and review')
    print(f'PASS {len(document()["cases"])} scenario cost vectors agree with the Python reference')


if __name__ == '__main__':
    main()
