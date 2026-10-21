import hashlib,html,json,shutil
from pathlib import Path
from PIL import Image

repo=Path('<PROJECT>')
base=repo/'build/dev/reviews/world-a-fixed-workflows-20261021T150315Z'
archive=repo/'docs/research/editor-usability-fixed-2026-10-21'
archive.mkdir(exist_ok=True)
runs=[('full-31',base),('inventory-17',base/'owner-followup')]
review={'date':'2026-10-21','scope':'Offscreen world A copy workflows and rendered field inspection','runs':[],'original_world_unchanged':True,'all_images_visually_reviewed':True,'limitations':['No visible windows or real mouse/keyboard events','Map screenshots use the CPU path','Minecraft simulation is not tested']}
sections=[]
for label,source in runs:
    run=json.loads((source/'run.json').read_text())
    assert run['status']=='completed' and run['original_world_unchanged'] and run['sources_unchanged'] and run['configuration_unchanged']
    assert not run['step_failures']
    verification=json.loads((source/'independent-verification.json').read_text())
    assert verification['result']=='passed' and verification['original_world_unchanged']
    target=archive/label
    for directory in ['shots','evidence','harness']:(target/directory).mkdir(parents=True,exist_ok=True)
    for name in ['run.json','sources.json','tour.json','original-world-before.json','original-world-after.json','copy-before.json','copy-after.json','independent-verification.json','test-summary.json','test-tests.json','build.log','tour.log']:
        shutil.copy2(source/name,target/'evidence'/name)
    for name in ['run_audit.py','independent_verify.py']:
        shutil.copy2(source/name,target/'harness'/name)
    shutil.copy2(source/'harness/EditorTourTests.swift',target/'harness/EditorTourTests.swift')
    for p in (source/'shots').iterdir():
        if p.suffix in ['.json','.snbt','.log']:shutil.copy2(p,target/'evidence'/p.name)
    frames=json.loads((source/'shots/frames.json').read_text())
    figures=[]
    for frame in frames:
        assert not frame['step_errors'] and not frame['terrain_errors']
        image_source=source/'shots'/frame['image']
        image_target=target/'shots'/(image_source.stem+'.jpg')
        with Image.open(image_source) as im:
            im.convert('RGB').resize((1480,800),Image.Resampling.LANCZOS).save(image_target,quality=93,subsampling=0,optimize=True)
        note=''
        if label=='full-31' and frame['name'].startswith(('09-','17-')):note='На этом снимке найден EXT13: поля слота отстают от сетки. Исправление проверено в inventory-17.'
        figures.append('<figure><a href="'+str(image_target.relative_to(archive))+'"><img loading="lazy" src="'+str(image_target.relative_to(archive))+'" alt="'+html.escape(frame['name'])+'"></a><figcaption><strong>'+html.escape(frame['name'])+'</strong><p>'+html.escape(frame['state'])+'</p><p>'+note+'</p></figcaption></figure>')
    title='31 кадр после первого исправления' if label=='full-31' else '17 кадров после исправления полей Item/Quantity'
    sections.append('<section id="'+label+'"><h2>'+title+' · '+run['head'][:8]+'</h2><p><a href="'+label+'/evidence/run.json">Команды, PID и результаты</a> · <a href="'+label+'/evidence/independent-verification.json">Независимое чтение MCA/NBT</a></p>'+''.join(figures)+'</section>')
    review['runs'].append({'name':label,'head':run['head'],'frames':len(frames),'result':run['status'],'known_visual_defect':'EXT13 in frames 09/17, fixed by inventory-17' if label=='full-31' else None,'source_archive_sha256':run['source_archive_sha256'],'original_world_unchanged':True,'copy_changed_files':run['copy_changes']})

tests={
'document-debug':'20261021T150043.655588Z-a564d3',
'document-release':'20261021T150401.601608Z-27c877',
'interface-debug':'20261021T153252.160037Z-6c988f',
'interface-release':'20261021T153914.548755Z-53e869',
'development-failure-document':'20261021T145554.336060Z-e231ee',
'development-failure-layout':'20261021T152720.044318Z-ac83fc',
'code-review-check-1':'20261021T151204.363135Z-950018',
'code-review-check-2':'20261021T154738.856449Z-d4ce4e',
'release-build':'20261021T155411.392445Z-bc4487'}
for label,identifier in tests.items():
    source=repo/'build/dev/runs'/identifier
    target=archive/'checks'/label
    target.mkdir(parents=True,exist_ok=True)
    run=json.loads((source/'run.json').read_text())
    for p in source.iterdir():
        if p.is_file() and p.suffix in ['.json','.log']:shutil.copy2(p,target/p.name)
    if not label.startswith('development-failure'):assert run['status']=='passed'
review['checks']={label:json.loads((archive/'checks'/label/'run.json').read_text())['status'] for label in tests}
(archive/'review.json').write_text(json.dumps(review,ensure_ascii=False,indent=2)+'\n')
(archive/'index.html').write_text('<!doctype html><html lang="ru"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>World A · повторная проверка</title><style>body{font:16px system-ui;max-width:1540px;margin:32px auto;padding:0 20px;background:#f4f1e8;color:#17281e}a{color:#075d49}nav{display:flex;gap:24px}section{margin-top:48px}figure{margin:32px 0;background:#fff;padding:12px;border:1px solid #bdc7bd}img{width:100%;height:auto}figcaption{overflow-wrap:anywhere}figcaption p{font-size:14px}</style><h1>World A · 48 проверочных кадров</h1><p>21 октября 2026. Сцена: offscreen Metal. Карты: CPU. Оригинал A не изменён, записи — только во временные копии.</p><p>Первый проход подтвердил исправления истории и обнаружил отдельное отставание полей слота (EXT13). Второй проход проверяет его исправление. Ошибки разработки сохранены отдельно в checks.</p><nav><a href="#full-31">31 кадр</a><a href="#inventory-17">17 кадров инвентаря</a><a href="../structura-editor-usability-2026-10-21.md">Наблюдения и удобство</a><a href="review.json">Результаты</a></nav>'+''.join(sections)+'</html>')
(archive/'README.md').write_text('''# Повторная проверка исправлений редактора

21 октября 2026. [Галерея 48 кадров](index.html), [результаты](review.json),
[наблюдения и приёмка](../structura-editor-usability-2026-10-21.md).

Первый проход: 31 кадр, снимок `1252e70c`. Проверены ошибки количества,
Preview/Apply/Save/Undo/Redo, незавершённый ввод при смене сундука, перенос жителя
между чанками, повторное открытие, читаемость XYZ, три среза и имя Pig Stamp.
Типизированный инспектор совпадает с документом. На кадрах 09/17 замечен ещё один
дефект: сетка содержит Diamond ×7, а поля Item/Quantity сброшены. Это EXT13.

Второй проход: 17 кадров, снимок `828691c4`. После исправления EXT13 проверяются
также значения контроллера Item/Quantity, сохранение ввода и его отмена.
Оба независимых чтения MCA/NBT прошли; все 676 файлов оригинала A неизменны.

В checks сохранены целевые Debug/Release-наборы и два неуспешных промежуточных
запуска до исправлений. Они не заменены зелёными результатами. Наборы частично
пересекаются: 145 и 88 тестовых исполнений на каждую конфигурацию. Итоговый
Release собран без запуска окна.
Команды, PID, логи, исходные хеши и результаты находятся в evidence и checks;
точный исследовательский съёмщик и независимый читатель — в harness.

JPEG уменьшены до 1480×800 для постоянного просмотра; полные PNG, .xcresult и
source.tar сохранены в `build/dev/reviews/world-a-fixed-workflows-20261021T150315Z`.
Снимки исходников привязаны к Git-коммитам. Три изменения только временного
съёмочного workspace перечислены в run.json; они не входят в приложение.

Окно и живые жесты не запускались; карты снимались CPU-путём, сцена — offscreen
Metal. Проверки записи не доказывают поведение последующей симуляции Minecraft.
''')
shutil.copy2(Path(__file__),archive/'archive_review.py')
files={str(p.relative_to(archive)):{'bytes':p.stat().st_size,'sha256':hashlib.sha256(p.read_bytes()).hexdigest()} for p in sorted(archive.rglob('*')) if p.is_file() and p.name!='provenance.json'}
(archive/'provenance.json').write_text(json.dumps({'files':files},indent=2)+'\n')
print(json.dumps({'archive':str(archive),'images':sum(1 for _ in archive.rglob('*.jpg')),'files':len(files),'bytes':sum(v['bytes'] for v in files.values())}))
