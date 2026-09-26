from __future__ import annotations
from pathlib import Path
from collections import defaultdict, Counter
import csv, hashlib, html, json, re, shutil
from markdown_it import MarkdownIt
from bs4 import BeautifulSoup, NavigableString

ROOT=Path(__file__).resolve().parent
DATA=ROOT/'data'; DATA.mkdir(exist_ok=True)
OLD=DATA  # All inputs ship alongside this generator; no network required.
tech=json.loads((OLD/'techniques.json').read_text())
sources=[s for s in json.loads((OLD/'sources.json').read_text()) if s['id'].startswith('S')]
bench=json.loads((OLD/'benchmarks.json').read_text())
rankings=json.loads((OLD/'rankings.json').read_text())
results=json.loads((ROOT/'reference_tests/results.json').read_text())
rechecked=set('S02 S03 S04 S06 S07 S08 S10 S11 S12 S13 S15 S19 S21 S22 S32 S35 S40 S43 S49 S62 S66 S67 S68 S71 S72 S73'.split())
for s in sources:
    s['verification_this_edition']='RECHECKED_SELECTED_PRIMARY_CONTENT' if s['id'] in rechecked else 'INHERITED_FROM_PREVIOUS_RESEARCH'
    s['current_note']='Первичный материал выборочно перечитан; производительность Structura не измерялась.' if s['id'] in rechecked else 'Источник и прежняя аннотация перенесены из предыдущей карты; не заявляется новое полное прочтение/воспроизведение.'
new=[
('N01','Structura overview_ui.py: установка при движении','https://github.com/kirimba1024/structura-edit/blob/a302ff6000f1513da89bb8c41d79f4616a9aaa67/src/structura_edit/overview_ui.py','CODE','Условие uploading и обработка жизненного цикла overview','Прочитан pinned-код; не замерено поведение пользовательского мира'),
('N02','Apple: Setting resource storage modes','https://developer.apple.com/documentation/metal/setting-resource-storage-modes','OFFICIAL_DOC','Storage modes и модель памяти Metal','Доступность/оптимальность зависит от устройства'),
('N03','Apple: Storage modes for Intel and AMD GPUs','https://developer.apple.com/documentation/metal/choosing-a-resource-storage-mode-for-intel-and-amd-gpus','OFFICIAL_DOC','Различия shared/private/managed на соответствующих устройствах','Не переносить правила legacy managed на все UMA платформы'),
('N04','SQLite: Write-Ahead Logging','https://www.sqlite.org/wal.html','OFFICIAL_DOC','Reader/writer, checkpoint и ограничения WAL','Не доказывает атомарность нескольких Minecraft region files'),
('N05','Zarr: Arrays and sharding','https://zarr.readthedocs.io/en/main/user-guide/arrays/','OFFICIAL_DOC','Chunk/shard granularity и read/write tradeoffs','Контраст форматов, не рекомендация заменить SQLite'),
('N06','Voxel Tools: VoxelMesherBlocky','https://voxel-tools.readthedocs.io/en/latest/api/VoxelMesherBlocky/','PROJECT_DOC','Блочный mesher и свойства поддерживаемого пути','API конкретной версии; не benchmark Structura'),
('N07','AMD: RDNA Performance Guide','https://gpuopen.com/learn/rdna-performance-guide/','VENDOR_GUIDE','Submission, shader/memory и аппаратные ограничения','Рекомендации hardware-dependent; измерять на поддержанных GPU'),
('N08','NVIDIA: Async Compute and Overlap','https://developer.nvidia.com/blog/advanced-api-performance-async-compute-and-overlap/','VENDOR_GUIDE','Условия пользы асинхронного перекрытия','Async не увеличивает общий bandwidth и может усиливать конкуренцию'),
('N09','Kitware: WebGPU occlusion culling in VTK','https://www.kitware.com/webgpu-occlusion-culling-in-vtk/','ENGINE_ARTICLE','Практическая двухпроходная Hi-Z схема в VTK WebGPU','Не свойство используемого сейчас OpenGL mapper'),
('N10','Voxel Tools: VoxelLodTerrain','https://voxel-tools.readthedocs.io/en/latest/api/VoxelLodTerrain/','PROJECT_DOC','Сфера применения smooth/blocky LOD','Не готовый Minecraft-editor backend'),
('N11','VTK: vtkClipClosedSurface','https://vtk.org/doc/nightly/html/classvtkClipClosedSurface.html','API_DOC','Топологические требования и ограничения clipping/capping','Не универсальный realtime cap для arbitrary Minecraft meshes'),
('N12','Qt: QOpenGLContext','https://doc.qt.io/qt-6/qopenglcontext.html','API_DOC','Контексты и resource sharing','Sharing требует совместимых контекстов/device'),
('N13','Perfetto: Trace Processor Python API','https://perfetto.dev/docs/analysis/trace-processor-python','OFFICIAL_DOC','Машинный анализ временных трасс','API для анализа, не готовая инструментация Structura'),
('N14','Perfetto: Clock synchronization','https://perfetto.dev/docs/concepts/clock-sync','OFFICIAL_DOC','Clock domains и преобразование timestamp','Нельзя складывать CPU/GPU timestamp без mapping'),
('N15','Qt: Threads and QObjects','https://doc.qt.io/qt-6/threads-qobject.html','API_DOC','Thread affinity, queued delivery и GUI ownership','Правила Qt, не гарантия отсутствия application races'),
('N16','deck.gl: TileLayer refinement strategies','https://deck.gl/docs/api-reference/geo-layers/tile-layer','PROJECT_DOC','Best-available и non-overlapping покрытие тайлов','2D tile fallback не заменяет seam contract 3D-HLOD'),
]
for i,title,url,kind,supports,limits in new:
    sources.append(dict(id=i,title=title,url=url,kind=kind,year='—',checked='2026-09-15',supports=supports,limitations=limits,verification_this_edition='RECHECKED_SELECTED_PRIMARY_CONTENT',current_note='Первичный материал выборочно перечитан в этой редакции; интеграция и аппаратные измерения отдельно.'))
for name in ['techniques.json','techniques.csv','benchmarks.json','benchmarks.csv','rankings.json','rankings.csv','roadmap.json','roadmap.csv','hardware.json','hardware.csv','dependency_order.json']:
    if (OLD/name).resolve() != (DATA/name).resolve():
        shutil.copy2(OLD/name,DATA/name)
# The earlier workbook is copied byte-for-byte: no rescoring or spreadsheet editing.
if (OLD/'decision_matrix.xlsx').exists():
    shutil.copy2(OLD/'decision_matrix.xlsx',DATA/'decision_matrix_previous_edition.xlsx')
(DATA/'sources.json').write_text(json.dumps(sources,ensure_ascii=False,indent=2))
with (DATA/'sources.csv').open('w',encoding='utf-8-sig',newline='') as f:
    w=csv.DictWriter(f,fieldnames=list(sources[0]));w.writeheader();w.writerows(sources)
(ROOT/'reference_tests/README.md').write_text('''# Эталонные модели корректности\n\nЗапуск: `python test_contracts.py --json results.json`. Python 3.10+, стандартная библиотека; нет GPU, GUI, сетевых вызовов и ожиданий через sleep.\n\nЭто не код Structura и не production scheduler. Проверяется дискретная логика координат, масок, разреза полных кубов, простого greedy, пирамиды, покрытия и безопасного принятия ресурсов.\n\nSQLite-проверка использует реальный временный файл и резкое завершение дочернего процесса до/после commit. Она не моделирует power loss, torn writes и атомарное сохранение Minecraft.\n\nРезультат конкретного запуска в `results.json`; время выполнения unittest не является mesher/GPU-бенчмарком. Скрипт выводит текущие Python/SQLite версии и SHA-256 самого себя. `test_output.txt` — сохранённый stdout/stderr выполненного запуска.\n''')
parts=sorted((ROOT/'parts').glob('*.md'))
main='\n\n'.join(p.read_text() for p in parts)
# make earlier reader path precise
main=main.replace('разделы 1–5, 13–18, 24–29','разделы 1–5, 13–18, 26–31').replace('— 24, 26, 28 и приложенные тесты','— 24, 29–30 и приложенные тесты')
main=main.replace('функция Replace и карты', 'функция Replace и карты')

# Measured reference tests appendix
c=results['counters']
test_rows=[
('Координаты секций','16 388 координатных случаев','Разложение по floor division при отрицательных координатах'),
('Маски граней',f"{c['bitmask_configurations']:,} конфигурации; {c['unit_face_boolean_comparisons']:,} булевых сравнений".replace(',',' '),'Полная строка из 16 кубов и два halo-бита; обе стороны'),
('2D greedy',str(c['greedy_attribute_masks'])+' масок','Совпадение attribute coverage, отсутствие перекрытия прямоугольников'),
('Осевое отсечение кубов',str(c['axis_cut_cases'])+' случаев','Оставленные грани + новые cap совпадают с full rebuild'),
('Контрпример 3D mip','1 конструктивный пример','Агрегат объёма не восстанавливает точный слой'),
('Incremental mip',f"{c['slice_incremental_edits']} edits; {c['incremental_mip_ancestors']} parent updates",'Суммарная 2D пирамида после каждого edit совпадает с полной'),
('HLOD frontier',f"{c['frontier_transitions']} замен; 512 модельных листьев",'Каждый лист покрыт ровно одним видимым узлом'),
('Порядок ответов',f"{c['arrival_permutations']} перестановок",'Результат не меняет текущий вид и shared request не дублируется'),
('Admission и retirement','1 сценарий памяти','Old+new peak и освобождение только по завершённому serial'),
('Проекция',f"{c['projection_samples']:,} численных случаев".replace(',',' '),'Проверка выведенной оценки для соответствующих точек, не качества изображения'),
('Rebase',f"{c['scalar_rebase_cases']} тройки значений",'Таблица base/local/remote для скаляра'),
('SQLite process crash',f"{c['sqlite_abrupt_process_exits']} резких завершения процесса",'Публикация manifest до/после commit в проверенном окружении'),
]
checks=['# Приложение A. Выполненные эталонные проверки','',f"**Фактический результат:** {results['tests_run']} тестовых методов, {results['failures']} failures, {results['errors']} errors. Python {results['python']}, SQLite {results['sqlite']}, {results['platform']}.",'',
'| Модель | Объём проверки | Что именно установлено |','|---|---|---|']
checks+=['| '+' | '.join(r)+' |' for r in test_rows]
checks+=['','**Граница:** это не полное доказательство production-реализации и не performance benchmark. Не проверены VTK, GPU-драйвер, lossy-стыки, arbitrary models, вся система планирования, реальный мир пользователя и питание диска.','',f"SHA-256 проверочного кода: `{results['code_sha256']}`.",'','Команда воспроизведения: `python reference_tests/test_contracts.py --json reference_tests/results.json`. Полные исходники и результаты находятся в комплекте.']
checks_md='\n'.join(checks)

# Benchmarks appendix
bparts=['# Приложение B. Реестр опубликованных измерений','','Числа принадлежат авторам источников. Поле `Reproduced_here` означает отсутствие нового воспроизведения именно этого benchmark. Собственные модельные тесты из приложения A не меняют этот статус.']
for b in bench:
    bparts += [f"\n## {b['ID']}. {b['Published_result']}",f"**Условия:** {b['Conditions']}",f"**Измерено:** {b['Measured_scope']}",f"**Не доказано:** {b['NOT_proven']}",f"**Качество свидетельства:** {b['Quality']}",f"**Связанные техники:** {b['Techniques']}. **Источники:** [{b['Source_IDs'].replace('; ', ',')}].",f"**Повторение здесь:** {b['Reproduced_here']}"]
bench_md='\n\n'.join(bparts)

# Rankings retained with explicit subjective scope
rparts=['# Приложение C. Десять независимых рейтингов','','Рейтинги перенесены из предыдущей карты, не являются новыми benchmark. Фильтр по bottleneck, prerequisites и платформе применяется до ранга. Выбор главы 31 имеет приоритет над попыткой внедрить весь верх рейтинга.']
groups=defaultdict(list)
for r in rankings:groups[r['Ranking']].append(r)
for title,rows in groups.items():
    rparts += ['\n## '+title,rows[0]['Criterion'],'| Место | Техника | Почему | Условие и оговорка |','|---|---|---|---|']
    for r in rows:
        esc=lambda s: str(s).replace('|',' / ').replace('\n',' ')
        rparts.append('| '+' | '.join(map(esc,[r['Rank'],r['ID']+' — '+r['Technique'],r['Why'],r['Conditions']+'; '+r['Caveat']]))+' |')
rank_md='\n\n'.join(rparts[:3])+'\n'+'\n'.join(rparts[3:])

# Full readable technique cards. All original 46 columns remain in CSV/JSON.
fields=[('Основная идея','Core_idea'),('Главный bottleneck','Primary_bottleneck'),('Оценки CPU / GPU / RAM / VRAM / bandwidth / latency',None),('Сложность реализации / отладки; дополнительный код',None),('Алгоритмическая оценка / худший случай','Complexity_worst_case'),('Память и дополнительные расходы','Memory_overhead'),('Память: исходная полевая оценка','Memory_complexity'),('Геометрия и draw','Geometry_draw_effect'),('Синхронизация','Synchronization'),('Динамический / статический мир; малый масштаб / огромная дальность; LOD',None),('Аппаратные требования','Hardware'),('Предпосылки','Dependencies'),('Сочетания','Synergies'),('Конфликты','Conflicts'),('Типичные отказы','Failure_modes'),('Когда полезно','When_helps'),('Когда не помогает','When_NOT_helps'),('Практический порог масштаба','Scale_gate'),('Основание и уверенность',None),('Реализации / материалы','Real_implementations'),('Рекомендация / приоритет',None)]
def explain_fields(t):
    out=[]
    for label,key in fields:
        if key:
            val=t.get(key,'') or 'Нет отдельного условия в исходной матрице; это не означает отсутствие ограничений.'
        elif label.startswith('Оценки'):
            val=' / '.join(t[k] for k in ['CPU_gain','GPU_gain','RAM_gain','VRAM_gain','Bandwidth_gain','Stutter_latency_gain'])+'; качественные оценки, не проценты.'
        elif label.startswith('Сложность'):
            val=f"{t['Implementation_complexity']} / {t['Debug_complexity']} по шкале 1–5; {t['Additional_code']}"
        elif label.startswith('Динамический'):
            val=' / '.join(t[k] for k in ['Dynamic_world','Static_world'])+'; '+ ' / '.join(t[k] for k in ['Small_scale','Huge_distance'])+'; '+t['LOD_usefulness']
        elif label.startswith('Основание'):
            val=f"{t['Evidence_quality']}; mechanism={t['Mechanism_confidence']}, inherited performance rating={t['Performance_confidence']}. Не подтверждение эффекта в Structura."
        else:
            val=f"{t['Recommendation']}; phase={t['Phase']}, priority={t['Priority']}; inherited effect/complexity={t['Effect_complexity_score']}. Это экспертная эвристика."
        out.append((label,str(val)))
    return out
card_parts=['# Приложение D. Справочник 144 техник','','Это расширение прежней сравнительной матрицы в читаемые карточки. Каталог сохранён без пересчёта оценок, чтобы не выдавать новую уверенность без новых измерений. Подробные решения основного отчёта имеют приоритет. Условия и failure modes важнее одного score.','','CPU/GPU/RAM/VRAM/bandwidth/latency — отдельные направления эффекта. LOW не означает, что техника плохая; она может не воздействовать на данный bottleneck. Шкала сложности 1–5 — оценка сопутствующей реализации и отладки, не число строк.']
for t in tech:
    card_parts += [f"\n## {t['ID']}. {t['Technique']}",f"Категория: **{t['Category']}**. Статус: {t['Status']}."]
    for label,val in explain_fields(t):card_parts.append(f'**{label}:** {val}')
    card_parts.append('**Источники:** ['+', '.join(re.findall(r'S\d+',t['Source_IDs']))+'].')
    if t['Published_benchmarks']:card_parts.append('**Опубликованные сравнения:** '+t['Published_benchmarks']+'.')
cards_md='\n\n'.join(card_parts)

# glossary
terms=[('Block state','Точный тип блока и его свойства; не усреднённый цвет.'),('Section / ExactBrick','Точная секция 16³; единица данных, не обязательно draw unit.'),('Chunk column','Горизонтальная Minecraft-колонка 16×16 с набором вертикальных секций.'),('Halo','Соседние данные, необходимые алгоритму у границы.'),('MeshPacket','Самостоятельный подготовленный пакет геометрии с версией и размерами.'),('Render region','Группа пространственных пакетов для команд рисования, не монолитный rebuild.'),('HLOD frontier','Неперекрывающееся по логическому владению покрытие выбранными узлами дерева.'),('SSE','Оценка экранного размера ошибки; не FPS и не абсолютное доказательство visual fidelity.'),('QEM','Quadric error metrics, семейство локальных метрик полигонального упрощения.'),('Staging','Временные данные передачи CPU→GPU.'),('Resident','Ресурсы, доступные на конкретном уровне RAM/GPU.'),('Retired','Ресурсы, уже не выбранные приложением, но ещё используемые завершавшимися командами.'),('Admission','Допуск работы после проверки и резервирования её стоимости.'),('Singleflight','Одна совместная загрузка по ключу для нескольких потребителей.'),('Snapshot','Согласованная принятая версия; не набор свободно меняющихся файлов.'),('Revision','Версия состояния; различать document, content и view revisions.'),('ROP / fill rate','Поздняя пиксельная обработка/темп заполнения; другое ограничение, чем число вершин.'),('Overdraw','Несколько fragment contributions на пиксель; особенно дорог при прозрачности.'),('MDI','MultiDrawIndirect: пакетная отправка команд из буфера на поддерживаемом API.'),('UMA','Общая физическая память CPU/GPU; синхронизация и bandwidth не исчезают.'),('AoS / SoA','Массив структур / структура массивов. Выбор зависит от pattern доступа, не от моды.'),('SIMD','Обработка нескольких однотипных значений одной векторной инструкцией.'),('CAS','Content-addressed storage; идентификация результатов по полным входам/содержимому.'),('MVCC / copy-on-write','Сосуществование версий/запись новой версии вместо мутации читательского снимка.'),('p95 / p99','Процентили распределения; не максимальное время и не среднее нескольких percentile.'),('Confidence','Оценка доказательств; не вероятность отсутствия багов и не размер ускорения.')]
gloss_md='# Приложение E. Краткий словарь\n\n| Термин | Значение в отчёте |\n|---|---|\n'+'\n'.join('| '+a+' | '+b+' |' for a,b in terms)

srcparts=['# Приложение F. Реестр источников и происхождение данных','','Источники первичные или инженерные; старые работы используются для алгоритмов, не для переноса исторического FPS. «Перечитан» означает выборочную повторную проверку поддерживающего материала, а не запуск реализации. Внешние ссылки нужны только для перехода к оригиналу: сам отчёт работает офлайн.']
for s in sources:
    status='Перепроверен в этой редакции' if s['verification_this_edition'].startswith('RECHECKED') else 'Перенесён из предыдущего исследования'
    srcparts += [f"\n## {s['id']}. {s['title']}",f"**Тип:** {s['kind']}. **Статус:** {status}.",f"**Что подтверждает:** {s['supports']}",f"**Ограничения:** {s['limitations']}",f"**Примечание текущей редакции:** {s['current_note']}",f"**Оригинал:** {s['url']}"]
sources_md='\n\n'.join(srcparts)

allmd='\n\n'.join([main,checks_md,bench_md,rank_md,cards_md,gloss_md,sources_md])
allmd=allmd.replace('````','```')
(ROOT/'structura_full_engine_report.md').write_text(allmd)

md=MarkdownIt('commonmark',{'html':True,'typographer':False}).enable('table')
# body excluding machine-rendered cards and sources, for controlled fast navigation
body_markdown='\n\n'.join([main,checks_md,bench_md,rank_md])
soup=BeautifulSoup(md.render(body_markdown),'html.parser')
chapters=[]
first_h1=True
for h in soup.find_all(re.compile('^h[1-6]$')):
    txt=h.get_text()
    level=int(h.name[1])
    if h.name=='h1':
        if first_h1:
            h['id']='report-title';first_h1=False
            continue
        m=re.match(r'(\d+)\.',txt)
        hid='chapter-'+m.group(1) if m else 'appendix-'+{'A':'tests','B':'benchmarks','C':'rankings'}.get(re.search('Приложение ([A-Z])',txt).group(1),'other')
        h['id']=hid;h.name='h2';h['class']=['chapter-title'];chapters.append((hid,txt))
    else:
        h.name='h'+str(min(level+1,6))
        hid='h-'+hashlib.sha1(txt.encode()).hexdigest()[:10]
        h['id']=hid
for table in soup.find_all('table'):
    wrap=soup.new_tag('div',attrs={'class':'table-scroll'});table.wrap(wrap)

# Replace citations in textual nodes, not raw markup, preserving code and URLs.
source_ids={s['id'] for s in sources}
citation_re=re.compile(r'\[((?:S|N)\d{2}(?:\s*[,;]\s*(?:S|N)\d{2})*)\]')
def link_cites(dom):
    for node in list(dom.find_all(string=True)):
        if node.parent and node.parent.name in ('code','pre','script','style','a'):continue
        text=str(node)
        if not citation_re.search(text):continue
        fragments=[];end=0
        for m in citation_re.finditer(text):
            fragments.append(html.escape(text[end:m.start()]))
            ids=re.findall(r'[SN]\d{2}',m.group(1))
            fragments.append('<span class="citations">'+''.join('<a href="#source-'+x+'" title="Источник '+x+'">'+x+'</a>' for x in ids)+'</span>')
            end=m.end()
        fragments.append(html.escape(text[end:]))
        replacement=BeautifulSoup(''.join(fragments),'html.parser')
        node.replace_with(replacement)
link_cites(soup)
body=str(soup)

# Helpful offline cross-navigation, no browser scripting needed for actual reading.
category_counts=Counter(t['Category'] for t in tech)
card_html=[]
for t in tech:
    fields_html=''.join('<dt>'+html.escape(label)+'</dt><dd>'+html.escape(val)+'</dd>' for label,val in explain_fields(t))
    sources_links=' '.join('<a href="#source-'+sid+'">'+sid+'</a>' for sid in re.findall(r'S\d+',t['Source_IDs']))
    klass='must' if t['Recommendation']=='MUST' else 'conditional'
    search=(t['ID']+' '+t['Category']+' '+t['Technique']+' '+t['Primary_bottleneck']+' '+t['Core_idea']).lower()
    card_html.append(f'''<details class="tech-card" id="tech-{t['ID']}" data-search="{html.escape(search,quote=True)}" data-category="{html.escape(t['Category'])}">
<summary><span class="tech-id">{t['ID']}</span><span class="tech-name">{html.escape(t['Technique'])}</span><span class="pill {klass}">{html.escape(t['Recommendation'])}</span></summary>
<div class="tech-body"><p class="muted">{html.escape(t['Category'])} · Phase {t['Phase']} · Priority {t['Priority']} · исходная матрица, без новых замеров</p><dl>{fields_html}</dl><p class="sources-line">Источники: {sources_links}</p>{('<p>Сравнения: '+html.escape(t['Published_benchmarks'])+'</p>') if t['Published_benchmarks'] else ''}</div></details>''')
card_section='''<section id="appendix-techniques"><h2 class="chapter-title">Приложение D. Справочник 144 техник</h2>
<p>Ниже — все техники прежней матрицы в читаемом виде. Оценки перенесены, а не пересчитаны: это экспертные ориентиры, не новые измерения. Решения глав 26–31 имеют приоритет. Полные 46 полей доступны в CSV/JSON.</p>
<div class="catalog-tools"><input id="tech-search" type="search" aria-label="Поиск техники" placeholder="Поиск: meshing, память, T059…"><select id="category-filter" aria-label="Категория"><option value="">Все категории</option>'''+''.join('<option>'+html.escape(k)+'</option>' for k in category_counts)+'''</select><span id="tech-count">144 / 144</span><button id="open-all" type="button">Раскрыть найденное</button><button id="close-all" type="button">Свернуть</button></div>
<div class="legend">CPU / GPU / RAM / VRAM / bandwidth / latency независимы. LOW ≠ плохая техника. Сложность 1–5 — экспертная оценка. Инструментальный score не является FPS-прогнозом.</div>
'''+''.join(card_html)+'</section>'
# clickable dependencies in cards only
cs=BeautifulSoup(card_section,'html.parser')
for node in list(cs.find_all(string=True)):
    if node.parent and node.parent.name in ('a','summary','script','style','option'):continue
    txt=str(node)
    if re.search(r'\bT\d{3}\b',txt):
        out=re.sub(r'\b(T\d{3})\b',lambda m:f'<a class="tech-link" href="#tech-{m[1]}">{m[1]}</a>',html.escape(txt))
        node.replace_with(BeautifulSoup(out,'html.parser'))
card_section=str(cs)

src_html=[]
for s in sources:
    verified=s['verification_this_edition'].startswith('RECHECKED')
    src_html.append(f'''<article class="source" id="source-{s['id']}"><h3><span>{s['id']}</span> {html.escape(s['title'])}</h3>
<p class="source-status">{('Перепроверен в этой редакции' if verified else 'Перенесён из предыдущего исследования')} · {html.escape(s['kind'])}</p>
<p><b>Подтверждает:</b> {html.escape(s['supports'])}<br><b>Ограничения:</b> {html.escape(s['limitations'])}</p>
<p class="muted">{html.escape(s['current_note'])}</p><a class="external" href="{html.escape(s['url'],quote=True)}" target="_blank" rel="noopener noreferrer">{html.escape(s['url'])}</a></article>''')
source_section='<section id="appendix-sources"><h2 class="chapter-title">Приложение F. Реестр источников</h2><p>95 источников и ссылок на первичные материалы. Некоторые позиции относятся к одному проекту или повторяют исходный материал с уточнённой областью: это не 95 независимых подтверждений. Статус каждой записи показывает происхождение проверки. Офлайн-чтение отчёта не требует открытия внешних ссылок.</p>'+''.join(src_html)+'</section>'
gloss_soup=BeautifulSoup(md.render(gloss_md),'html.parser');gloss_soup.h1.name='h2';gloss_soup.h2['id']='appendix-glossary';gloss_soup.h2['class']=['chapter-title']
for table in gloss_soup.find_all('table'):
    wrap=gloss_soup.new_tag('div',attrs={'class':'table-scroll'});table.wrap(wrap)
chapters += [('appendix-techniques','Приложение D. Все 144 техники'),('appendix-glossary','Приложение E. Словарь'),('appendix-sources','Приложение F. Источники')]
main_words=len(main.split());total_words=len(allmd.split())
info=dict(version='2.0',date='2026-09-15',main_chapters=31,appendices=6,techniques=len(tech),sources=len(sources),source_records_rechecked=sum(s['verification_this_edition'].startswith('RECHECKED') for s in sources),published_benchmarks=len(bench),new_gpu_benchmarks=0,reference_tests=results['tests_run'],reference_success=results['success'],main_words_whitespace=main_words,total_words_whitespace=total_words,pinned_commit='a302ff6000f1513da89bb8c41d79f4616a9aaa67',matrix_provenance='Copied byte-for-byte from earlier edition; rankings/scores not remeasured')
(ROOT/'report_metadata.json').write_text(json.dumps(info,ensure_ascii=False,indent=2))
css='''
:root{--ink:#172a3a;--muted:#526574;--nav:#102737;--teal:#086e70;--line:#dce5e8;--paper:#fff;--bg:#f2f5f5;--gold:#c18b2f;--mono:ui-monospace,SFMono-Regular,Consolas,"Liberation Mono",monospace}
*{box-sizing:border-box}html{scroll-behavior:smooth;scroll-padding-top:30px}body{margin:0;font:16px/1.7 -apple-system,BlinkMacSystemFont,"Segoe UI",Arial,sans-serif;color:var(--ink);background:var(--bg)}a{color:var(--teal);text-decoration-thickness:1px;text-underline-offset:3px}a:hover{color:#a15d08}#sidebar{position:fixed;left:0;top:0;bottom:0;width:292px;background:var(--nav);color:#e8f1f4;padding:24px 20px;overflow-y:auto;z-index:10}#sidebar .brand{font-size:24px;font-weight:750;letter-spacing:.05em}#sidebar .brand small{display:block;font-size:11px;letter-spacing:.13em;color:#a8c6cc;margin-top:4px}#sidebar .nav-note{font-size:12px;line-height:1.5;color:#b9cbd1;border-bottom:1px solid #33505d;padding-bottom:18px}#sidebar a{color:#c8dadf;text-decoration:none;display:block;font-size:12px;line-height:1.45;padding:6px 8px;margin:1px 0;border-radius:4px}#sidebar a:hover,#sidebar a.active{background:#204856;color:#fff}#sidebar .downloads{margin:14px 0;border-top:1px solid #33505d;padding-top:10px}.page{margin-left:292px;max-width:1500px;padding:34px 48px 72px}.hero{background:var(--nav);color:#edf7f8;border-radius:12px;padding:34px 38px;margin-bottom:26px;border-top:5px solid var(--gold)}.eyebrow{font-size:11px;font-weight:700;text-transform:uppercase;letter-spacing:.16em;color:#a9ccd2}.hero h1{font-size:39px;line-height:1.15;margin:14px 0 18px;font-weight:750;max-width:850px}.hero p{font-size:16px;max-width:830px;line-height:1.6;color:#cadde0}.hero .stat-grid{display:grid;grid-template-columns:repeat(4,1fr);gap:12px;margin-top:26px}.stat{padding:14px 12px;border:1px solid #39545f;border-radius:7px}.stat b{display:block;font-size:25px;line-height:1.2}.stat span{font-size:11px;color:#b6d0d5}.contract-strip{padding:14px 20px;margin:22px 0;background:#e8f3f1;border-left:4px solid var(--teal);font-size:14px}.reading-links{display:flex;flex-wrap:wrap;gap:8px;margin:20px 0}.reading-links a{background:white;border:1px solid var(--line);padding:8px 11px;font-size:13px;border-radius:5px;text-decoration:none}.document{background:white;padding:34px 38px;border:1px solid var(--line);border-radius:9px;box-shadow:0 2px 7px #1232}#report-title{font-size:27px;line-height:1.3;color:var(--nav);margin-top:0}.document h2.chapter-title{font-size:28px;line-height:1.28;margin-top:58px;padding-top:24px;border-top:3px solid var(--teal);letter-spacing:-.02em}.document h3{font-size:20px;line-height:1.4;margin-top:30px}.document h4{font-size:17px;margin-top:23px}.document p{margin:13px 0 17px}.document strong{font-weight:650}.document blockquote{margin:22px 0;padding:12px 20px;background:#f0f6f6;border-left:4px solid var(--teal);color:#233f48}.document blockquote p{margin:6px 0}.document code{font:13px/1.6 var(--mono);background:#edf2f3;padding:2px 5px;border-radius:3px;overflow-wrap:anywhere}.document pre{background:#112c3b;color:#e3f2f3;border-radius:7px;padding:20px;overflow-x:auto;line-height:1.65}.document pre code{padding:0;background:transparent;color:inherit;white-space:pre;overflow-wrap:normal}.table-scroll{width:100%;overflow:auto;margin:22px 0;border:1px solid var(--line);border-radius:6px}table{width:100%;border-collapse:collapse;font-size:13px;line-height:1.55}th{background:#e9f1f2;text-align:left;padding:12px 13px;color:#173947;vertical-align:top;font-weight:650}td{padding:11px 13px;border-top:1px solid var(--line);vertical-align:top;min-width:110px}tr:nth-child(even) td{background:#fafcfc}.citations{white-space:normal}.citations a{font:10px var(--mono);display:inline-block;text-decoration:none;border:1px solid #c7dedb;background:#eef7f5;color:#12635f;border-radius:3px;padding:2px 4px;margin:0 2px;vertical-align:middle}.muted{color:var(--muted);font-size:13px}.catalog-tools{display:flex;flex-wrap:wrap;gap:8px;align-items:center;background:#eef4f4;padding:14px;border-radius:6px;margin:18px 0}.catalog-tools input{flex:1;min-width:210px}.catalog-tools input,.catalog-tools select,.catalog-tools button{font:inherit;font-size:13px;padding:9px 11px;border:1px solid #bfd0d3;border-radius:4px;background:white;color:var(--ink)}.catalog-tools button{cursor:pointer}.catalog-tools button:hover{background:#deefeb}.catalog-tools span{font-size:12px;color:var(--muted)}.legend{font-size:13px;background:#fff8e9;border-left:3px solid var(--gold);padding:14px;margin:15px 0 24px}.tech-card{border:1px solid var(--line);border-radius:6px;margin:9px 0;overflow:hidden;background:#fff}.tech-card summary{padding:13px 15px;cursor:pointer;display:flex;gap:12px;align-items:flex-start;line-height:1.4;font-size:14px;background:#f6f9f9}.tech-card summary:before{content:'＋';color:var(--teal);font-weight:700}.tech-card[open] summary:before{content:'−'}.tech-id{font:12px var(--mono);color:var(--muted);margin-top:2px;min-width:38px}.tech-name{font-weight:650;flex:1}.pill{display:inline-block;padding:3px 7px;font-size:10px;letter-spacing:.04em;border-radius:4px;background:#e8ecef;color:#506477;white-space:nowrap}.pill.must{background:#d5eee7;color:#176d54}.tech-body{padding:14px 20px 20px}.tech-body dl{display:grid;grid-template-columns:minmax(170px,30%) 1fr;gap:0;font-size:13px;line-height:1.65;margin:15px 0}.tech-body dt,.tech-body dd{padding:9px 10px;border-top:1px solid var(--line);margin:0}.tech-body dt{font-weight:650;background:#f8fafb}.tech-body dd{overflow-wrap:anywhere}.tech-body .sources-line{font-size:13px}.source{padding:22px 0;border-bottom:1px solid var(--line);scroll-margin-top:24px}.source h3{font-size:17px;margin:0 0 7px}.source h3 span{font:12px var(--mono);color:var(--teal);margin-right:8px}.source-status{font-size:11px!important;text-transform:uppercase;letter-spacing:.045em;color:var(--muted)}.source p{font-size:13px;line-height:1.65;margin:8px 0}.source a.external{font:11px/1.5 var(--mono);overflow-wrap:anywhere}footer{font-size:12px;color:var(--muted);padding:28px 4px}button#print-button{border:1px solid #bfd0d3;border-radius:5px;padding:8px 12px;background:white;cursor:pointer;font-size:13px}.mobile-title{display:none}
@media(min-width:1700px){.page{max-width:1560px;margin-left:330px}#sidebar{width:310px}}
@media(max-width:1100px){#sidebar{width:242px;padding:18px 13px}.page{margin-left:242px;padding:23px}.document{padding:24px}.hero{padding:26px}.hero h1{font-size:32px}.hero .stat-grid{grid-template-columns:repeat(2,1fr)}}
@media(max-width:780px){#sidebar{position:relative;width:auto;height:auto;max-height:290px;padding:17px}#sidebar nav{columns:2;column-gap:12px}#sidebar .nav-note,#sidebar .downloads{display:none}#sidebar a{font-size:11px;break-inside:avoid}.page{margin:0;padding:14px}.document{padding:18px 16px}.hero{padding:23px}.hero h1{font-size:29px}.document h2.chapter-title{font-size:23px}.tech-card summary{flex-wrap:wrap}.tech-name{min-width:170px}.tech-body{padding:12px}.tech-body dl{display:block}.tech-body dt{padding-bottom:3px}.tech-body dd{border-top:0;padding-top:3px}.document pre{padding:13px}}
@media print{body{background:white;font-size:10pt;line-height:1.45}#sidebar,.reading-links,.catalog-tools,#print-button{display:none!important}.page{margin:0;padding:0;max-width:none}.document{border:0;box-shadow:none;padding:0}.hero{background:white!important;color:#172a3a!important;border:1px solid #bbb;padding:20px}.hero p,.hero .eyebrow,.hero .stat span{color:#344}.hero h1{font-size:26pt}.hero .stat-grid{grid-template-columns:repeat(4,1fr)}.document h2.chapter-title{page-break-before:always;margin-top:0;font-size:20pt}h2,h3,h4,summary{break-after:avoid}.table-scroll{overflow:visible}table{font-size:8pt}td,th{padding:5px;min-width:0}tr{break-inside:avoid}.tech-card{break-inside:auto}details .tech-body{display:block!important}.tech-card summary{background:#eee!important;font-size:11pt}.tech-body dl{font-size:9pt}pre{white-space:pre-wrap;break-inside:avoid}pre code{white-space:pre-wrap!important}a{color:inherit;text-decoration:none}.source a.external{font-size:8pt}footer{font-size:9pt}}
'''
nav=''.join(f'<a href="#{hid}">{html.escape(title)}</a>' for hid,title in chapters)
js='''
const cards=[...document.querySelectorAll('.tech-card')];
const q=document.querySelector('#tech-search'),cat=document.querySelector('#category-filter');
function filterCards(){let n=0;const v=q.value.trim().toLocaleLowerCase('ru');for(const c of cards){const ok=(!v||c.dataset.search.includes(v))&&(!cat.value||c.dataset.category===cat.value);c.hidden=!ok;if(ok)n++;}document.querySelector('#tech-count').textContent=`${n} / ${cards.length}`;}
q.addEventListener('input',filterCards);cat.addEventListener('change',filterCards);
document.querySelector('#open-all').onclick=()=>cards.filter(c=>!c.hidden).forEach(c=>c.open=true);
document.querySelector('#close-all').onclick=()=>cards.forEach(c=>c.open=false);
document.querySelector('#print-button').onclick=()=>window.print();
function showHash(){const id=decodeURIComponent(location.hash.slice(1));if(!id)return;const el=document.getElementById(id);if(!el)return;if(el.matches('.tech-card')){el.hidden=false;el.open=true;setTimeout(()=>el.scrollIntoView(),0);}}
window.addEventListener('hashchange',showHash);showHash();
let printState=[];window.addEventListener('beforeprint',()=>{printState=cards.map(c=>[c,c.open,c.hidden]);cards.forEach(c=>{c.open=true;c.hidden=false;});});window.addEventListener('afterprint',()=>printState.forEach(([c,o,h])=>{c.open=o;c.hidden=h;}));
const links=[...document.querySelectorAll('#sidebar nav a')];
const observer=new IntersectionObserver(entries=>{for(const e of entries)if(e.isIntersecting){links.forEach(l=>l.classList.toggle('active',l.hash==='#'+e.target.id));}},{rootMargin:'-10% 0px -75% 0px'});
document.querySelectorAll('.chapter-title').forEach(e=>observer.observe(e));
'''
page=f'''<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="description" content="Полный инженерный отчёт Structura: рендеринг Minecraft, HLOD, данные, streaming, редактор, срезы и проверка корректности."><title>Structura · Полный инженерный отчёт 2.0</title><style>{css}</style></head><body>
<aside id="sidebar"><div class="brand">STRUCTURA<small>ENGINEERING RESEARCH · 2.0</small></div><p class="nav-note">31 глава · 6 приложений<br>Решения, условия и проверяемые контракты. Без обещаний универсального FPS.</p><nav>{nav}</nav><div class="downloads"><a href="structura_full_engine_report.md">Текст Markdown</a><a href="data/techniques.csv">Матрица CSV</a><a href="data/decision_matrix_previous_edition.xlsx">Исходная матрица XLSX</a><a href="reference_tests/test_contracts.py">Проверочный код</a></div></aside>
<div class="page"><header class="hero"><div class="eyebrow">Minecraft world editor · architecture & graphics</div><h1>Не создавать лишнюю работу.<br>Не ждать её в кадре.</h1><p>Полное объяснение стратегии данных, мешей, LOD, карт, срезов, обновлений и аппаратных ограничений. От причины выигрыша до условий публикации и критериев реализации.</p><div class="stat-grid"><div class="stat"><b>31</b><span>инженерная глава</span></div><div class="stat"><b>144</b><span>техники в справочнике</span></div><div class="stat"><b>12 / 12</b><span>модельных тестов пройдено</span></div><div class="stat"><b>0</b><span>новых GPU-бенчмарков</span></div></div></header>
<div class="contract-strip"><b>Рекомендация:</b> завершённый mesh-based pipeline A → выбранные компоненты B. Extreme-подходы — после установленного ограничения, не как исходная архитектура.</div>
<div class="reading-links"><a href="#chapter-3">Аудит кода</a><a href="#chapter-14">Сравнение LOD</a><a href="#chapter-19">Срезы</a><a href="#chapter-26">Архитектуры A/B/C</a><a href="#chapter-27">План внедрения</a><a href="#appendix-techniques">144 техники</a><button id="print-button">Печать / сохранить PDF</button></div>
<main class="document">{body}{card_section}{str(gloss_soup)}{source_section}</main>
<footer>Редакция 2.0 · 15 сентября 2026 · Анализ Structura commit a302ff6. Отчёт, расчёты и reference models не заменяют интеграционную и аппаратную приёмку. Для чтения не требуются внешние скрипты или сетевые запросы.</footer></div><script>{js}</script></body></html>'''
(ROOT/'structura_full_engine_report.html').write_text(page)
print(json.dumps(info,ensure_ascii=False,indent=2))
