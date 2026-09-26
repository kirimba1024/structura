from pathlib import Path
from collections import Counter
from bs4 import BeautifulSoup
import csv, hashlib, json, re, zipfile
p=Path(__file__).resolve().parent
h=BeautifulSoup((p/'structura_full_engine_report.html').read_text(),'html.parser')
md=(p/'structura_full_engine_report.md').read_text()
ids=[x['id'] for x in h.select('[id]')]
sources=json.loads((p/'data/sources.json').read_text())
tech=json.loads((p/'data/techniques.json').read_text())
result=json.loads((p/'reference_tests/results.json').read_text())
source_ids={s['id'] for s in sources};tech_ids={t['ID'] for t in tech}
missing_sources=set(re.findall(r'\b[SN]\d{2}\b',md))-source_ids
missing_tech=set()
for t in tech:
 for field in ['Dependencies','Synergies','Conflicts']:
  missing_tech |= set(re.findall(r'T\d{3}',t[field]))-tech_ids
adj={t['ID']:re.findall(r'T\d{3}',t['Dependencies']) for t in tech}
visited=set();stack=set()
def dfs(v):
 if v in stack:raise AssertionError('dependency cycle '+v)
 if v in visited:return
 stack.add(v)
 for u in adj[v]:dfs(u)
 stack.remove(v);visited.add(v)
for v in adj:dfs(v)
broken=[a['href'] for a in h.select('a[href^="#"]') if a['href'][1:] not in ids]
missing_files=[a['href'] for a in h.select('a[href]') if not a['href'].startswith(('#','http:','https:','mailto:')) and not (p/a['href']).exists()]
checks={
 'main_chapters':len(h.select('h2[id^="chapter-"]')),
 'technique_cards':len(h.select('.tech-card')),
 'source_entries':len(h.select('.source')),
 'duplicate_html_ids':[k for k,n in Counter(ids).items() if n>1],
 'broken_internal_anchors':broken,
 'missing_local_targets':missing_files,
 'missing_source_refs':sorted(missing_sources),
 'missing_technique_refs':sorted(missing_tech),
 'dependencies_acyclic':True,
 'markdown_code_fences_balanced':len(re.findall(r'^```',md,re.M))%2==0,
 'reference_tests_success':result['success'],
 'reference_tests_run':result['tests_run'],
 'reference_code_hash_matches':hashlib.sha256((p/'reference_tests/test_contracts.py').read_bytes()).hexdigest()==result['code_sha256'],
 'new_gpu_benchmarks':0,
 'matrix_rows':len(tech),
 'matrix_fields':len(tech[0]),
 'source_provenance_explicit':all('verification_this_edition' in s for s in sources),
 'scope':'Structural package and executable reference-model checks, not an end-to-end Structura or GPU benchmark.'
}
assert checks['main_chapters']==31 and checks['technique_cards']==144 and checks['source_entries']==95
assert not any(checks[k] for k in ['duplicate_html_ids','broken_internal_anchors','missing_local_targets','missing_source_refs','missing_technique_refs'])
assert checks['reference_code_hash_matches'] and checks['markdown_code_fences_balanced']
(p/'validation.json').write_text(json.dumps(checks,ensure_ascii=False,indent=2))
print(json.dumps(checks,ensure_ascii=False,indent=2))
