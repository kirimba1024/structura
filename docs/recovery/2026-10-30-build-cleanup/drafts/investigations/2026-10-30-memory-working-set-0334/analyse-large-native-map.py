from pathlib import Path
import argparse
import json
import statistics

parser = argparse.ArgumentParser()
parser.add_argument('attempt')
args = parser.parse_args()
base = Path(__file__).resolve().parent
folder = base / ('large-native-map-' + args.attempt)
pointer = json.loads((folder / 'target-run.json').read_text())
run = json.loads((Path(pointer['directory']) / 'run.json').read_text())
report = json.loads((folder / 'large-world-native-map-isolation.json').read_text())
rows = report['cycles_after_ready']
sampling = report['sampling']
before, after = sampling.get('before'), sampling.get('after')

def extent(values):
    values = [value for value in values if value is not None]
    return [min(values), max(values)] if values else None

def median(values):
    return statistics.median(values) if values else None

returns = [row['ready_ms'] for row in rows]
budget = report['retention_budget_bytes']
growth = None if not before or not after else {'rss': after['rss_bytes'] - before['rss_bytes'], 'footprint': after['physical_footprint_bytes'] - before['physical_footprint_bytes']}
summary = {'run': pointer, 'run_status': run['status'], 'sources_unchanged': run.get('sources_unchanged'),
           'report_status': report['status'], 'reason': report.get('reason'), 'process_id': report['process_id'],
           'completed_cycles': len(rows), 'warmups': report['warmup_cycles'], 'sampling': sampling,
           'retained_growth_bytes': growth, 'budget_bytes': budget,
           'budget_passed': growth is not None and max(growth.values()) <= budget,
           'native_map_radius_chunks': report['native_map_radius_chunks'],
           'ready_columns_before_warmup': report['ready_columns_before_warmup'],
           'terrain_loaded_range': extent(row['terrain']['loaded'] for row in rows),
           'isolated_geometry_bytes_range': extent(row['isolated_geometry_bytes'] for row in rows),
           'device_allocated_bytes_range': extent(row['device_allocated_bytes'] for row in rows),
           'return_ms_median': median(returns), 'return_ms_first_five_median': median(returns[:5]),
           'return_ms_last_five_median': median(returns[-5:]),
           'capture_ms_median': median([row['capture_ready_ms'] for row in rows]),
           'temporary_save_ms_median': median([row['temporary_structure_save_ms'] for row in rows]),
           'max_waiting_jobs_after_ready': max((row['queues']['waiting'] for row in rows), default=None),
           'max_running_jobs_after_ready': max((row['queues']['running'] for row in rows), default=None),
           'all_previous_owners_released': len(rows) == 20 and all(row['previous_copy_released'] for row in rows),
           'native_map_last': rows[-1]['native_map'] if rows else None,
           'thermal_state_after': report['thermal_state_after'],
           'scope': report['scope']}
verified = [folder / 'world-before.json', folder / 'world-after.json']
summary['world_verification_records'] = [str(path) for path in verified if path.exists()]
accepted = json.loads((base / 'accepted-release-products.json').read_text())
products = folder / 'products-after.json'
summary['accepted_products_unchanged'] = products.exists() and json.loads(products.read_text()) == accepted['products']
(folder / 'analysis.json').write_text(json.dumps(summary, ensure_ascii=False, indent=2) + '\n')
print(json.dumps({key: value for key, value in summary.items() if key not in ['sampling', 'run']}, ensure_ascii=False, indent=2))
