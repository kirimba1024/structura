import hashlib,html,json,shutil
from pathlib import Path
from PIL import Image
repo=Path('<PROJECT>')
base=repo/'build/dev/reviews/world-a-usability-cdd0970d-20261021T165922Z'
archive=repo/'docs/research/editor-usability-repeated-2026-10-21'
archive.mkdir(exist_ok=True)
sections=[];reports=[]
for name,source in [('before',base),('fixed',base/'fixed')]:
    run=json.loads((source/'run.json').read_text())
    assert run['status']==('failed' if name=='before' else 'completed')
    assert run['original_world_unchanged'] and run['sources_unchanged'] and run['configuration_unchanged']
    assert run['captured_frames']==16
    assert run['step_failures'] if name=='before' else not run['step_failures']
    verification=json.loads((source/'independent-verification.json').read_text())
    assert verification['result']=='passed'
    target=archive/name
    for folder in ['shots','evidence','harness']:(target/folder).mkdir(parents=True,exist_ok=True)
    names=['run.json','tour.json','sources.json','original-world-before.json','original-world-after.json','copy-before.json','copy-after.json','build.log','tour.log','test-summary.json','test-tests.json','clone.json','clone.log','independent-verification.json','verification-run.json','independent.log']
    for filename in names:shutil.copy2(source/filename,target/'evidence'/filename)
    for filename in ['artifact-recovery.json','run-before-artifact-recovery.json']:
        if (source/filename).exists():shutil.copy2(source/filename,target/'evidence'/filename)
    if (source/'recover_frames.py').exists():shutil.copy2(source/'recover_frames.py',target/'harness/recover_frames.py')
    for p in (source/'shots').iterdir():
        if p.suffix in ['.json','.snbt','.log']:shutil.copy2(p,target/'evidence'/p.name)
    for filename in ['run_audit.py','independent_verify.py']:shutil.copy2(source/filename,target/'harness'/filename)
    shutil.copy2(source/'harness/EditorTourTests.swift',target/'harness/EditorTourTests.swift')
    frames=json.loads((source/'shots/frames.json').read_text())
    figures=[]
    for f in frames:
        assert not f['terrain_errors']
        original=source/'shots'/f['image'];destination=target/'shots'/(original.stem+'.jpg')
        with Image.open(original) as im:im.convert('RGB').resize((1480,800),Image.Resampling.LANCZOS).save(destination,quality=92,subsampling=0,optimize=True)
        image_path=str(destination.relative_to(archive));errors=' · '.join(f['step_errors'])
        figures.append('<figure><a href="'+image_path+'"><img loading="lazy" src="'+image_path+'" alt="'+html.escape(f['name'])+'"></a><figcaption><strong>'+html.escape(f['name'])+'</strong><p>'+html.escape(f['state'])+'</p><p class="error">'+html.escape(errors)+'</p></figcaption></figure>')
    title='До исправления · красные проверки' if name=='before' else 'После исправления · все проверки переходов прошли'
    sections.append('<section id="'+name+'"><h2>'+title+' · '+run['head'][:8]+'</h2><p><a href="'+name+'/evidence/run.json">Команды, PID и результат</a> · <a href="'+name+'/evidence/independent-verification.json">Независимое чтение MCA/NBT и побочные изменения чанка</a></p>'+''.join(figures)+'</section>')
    reports.append({'name':name,'head':run['head'],'frames':16,'status':run['status'],'step_failures':run['step_failures'],'source_archive_sha256':run['source_archive_sha256'],'original_world_unchanged':True,'copy_changes':run['copy_changes'],'known_remaining_effect':'Inventory-only save clears saved light and Heightmaps; not changed by this fix'})
checks={'debug':'20261021T170801.079419Z-359d6e','release':'20261021T171121.867052Z-42cad7','code-check':'20261021T171742.661723Z-33cb47','release-build':'20261021T173235.379124Z-b7fc4e'}
for name,identifier in checks.items():
    source=repo/'build/dev/runs'/identifier;target=archive/'checks'/name;target.mkdir(parents=True,exist_ok=True)
    run=json.loads((source/'run.json').read_text());assert run['status']=='passed' and run.get('sources_unchanged',True)
    for p in source.iterdir():
        if p.is_file() and p.suffix in ['.json','.log']:shutil.copy2(p,target/p.name)
review={'date':'2026-10-21','runs':reports,'checks':checks,'new_frames':32,'both_tours_visually_reviewed':True,'test_executions_per_configuration':122,'findings':{'EXT14':'Resolved input refusal cleared after successful acceptance; unrelated file failure retained','EXT15':'Working slot retained after draft refresh','EXT16':'Item ID error calls it a block; open wording issue','inventory_derived_data':'NBT-only save clears saved light and Heightmaps; open'},'limitations':['Offscreen Metal scene and CPU map captures','No visible window or hardware mouse/keyboard events','Minecraft simulation not tested'],'supplied_placement_report':'placement-report/report.md'}
(archive/'review.json').write_text(json.dumps(review,ensure_ascii=False,indent=2)+'\n')
(archive/'index.html').write_text('<!doctype html><html lang="ru"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Редактор · повторная работа</title><style>body{font:16px system-ui;max-width:1540px;margin:32px auto;padding:0 20px;background:#f4f1e8;color:#17281e}a{color:#075d49}nav{display:flex;gap:24px;flex-wrap:wrap}section{margin-top:48px}figure{background:white;border:1px solid #bac6bd;padding:12px;margin:32px 0}img{width:100%;height:auto}figcaption{overflow-wrap:anywhere}figcaption p{font-size:14px}.error{color:#8a3020}</style><h1>Редактор · 32 кадра повторной работы</h1><p>Выбор занятого слота, исправление отказа, удаление, Save/Undo/Redo, неверный ID, переключение и повторное открытие. Оригинал A не изменён.</p><p>До исправления сохранены красные проверки. После исправления потеря слота и прежний отказ закрыты. Независимая проверка также выявила сброс сохранённого света и Heightmaps при правке только инвентаря; это остаётся открытым.</p><nav><a href="#before">До исправления</a><a href="#fixed">После исправления</a><a href="../structura-editor-maturity-2026-10-21.md">Общие пробелы зрелости</a><a href="placement-report/report.md">Переданный тур размещения</a><a href="review.json">Результаты</a></nav>'+''.join(sections)+'</html>')
(archive/'README.md').write_text('''# Удобство повторной работы и общие пробелы

21 октября 2026. [Галерея 32 кадров](index.html), [результаты](review.json),
[разбор зрелости](../structura-editor-maturity-2026-10-21.md).

16 кадров до исправления (`cdd0970d`): семь переходов сбросили выбранный слот,
после исправления количества остался отказ. Тест сохранён красным.
16 кадров после исправления (`353bfdca`): те же проверки прошли.
Debug и Release — по 122 тестовых исполнения, без изменения исходников.
Итоговый Release собран без запуска окна.
Во втором запуске относительный путь кадров разрешился под /private/tmp. Кадры
скопированы без повторного запуска, с проверкой хешей. Исходный неполный отчёт
архиватора и протокол восстановления сохранены рядом с исправленным run.json.

Независимый стандартный Python-читатель MCA/NBT подтвердил три ожидаемых изменения:
Slot 10 — Gold Block ×2, Slot 13 — удалён, Slot 16 — Diamond ×6. Остальные поля
сундука, block states и биомы сохранены. Изменён один региональный файл копии;
все 676 файлов оригинала A неизменны.

Отдельно зафиксирован побочный результат: запись только Items сбрасывает свет
и Heightmaps чанка (-55, 35). Это не закрыто исправлением формы. Значения до/после
и различия секций сохранены в independent-verification.json каждого прогона.

В placement-report сохранены предоставленные пользователем отчёт, 12 кадров,
сценарии, логи, исследовательский съёмщик и инструменты сверки другого прохода.
Их происхождение сохранено отдельно; это не повторная проверка на нашем новом снимке.

Кадры — offscreen Metal и CPU-карты, без окна и аппаратных жестов. JPEG уменьшены
до 1480×800. Полные PNG, source.tar и .xcresult находятся в
`build/dev/reviews/world-a-usability-cdd0970d-20261021T165922Z`.
Команды, PID, логи и SHA-256 — в evidence; точные исследовательские инструменты —
в harness. Абсолютные пути соответствуют окружению прогона.
''')
shutil.copy2(Path(__file__),archive/'archive_review.py')
shutil.copy2(base/'verify_run.py',archive/'verify_run.py')
files={str(p.relative_to(archive)):{'bytes':p.stat().st_size,'sha256':hashlib.sha256(p.read_bytes()).hexdigest()} for p in sorted(archive.rglob('*')) if p.is_file() and p!=archive/'provenance.json'}
(archive/'provenance.json').write_text(json.dumps({'files':files},indent=2)+'\n')
print(json.dumps({'new_images':32,'supplied_images':12,'files':len(files),'bytes':sum(v['bytes'] for v in files.values())}))
