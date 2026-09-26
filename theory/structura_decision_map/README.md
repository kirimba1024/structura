# Structura decision map — 15.09.2026

Начать с `report.html` или `report.md`. Для планирования — `decision_matrix.xlsx`; для поиска без Excel — `technique_browser.html` (открывается локально, без сети). Для ИИ — `techniques.json`/CSV и самостоятельные sources/benchmarks/rankings/roadmap/hardware.

144 техники, 46 полей, 79 источников, 8 опубликованных сравнений, 10 независимых рейтингов. Сложности и gains — условные инженерные оценки, не обещания коэффициентов FPS. Score — эвристика; prerequisite/hardware важнее. Все implementation status — proposed/не замерено здесь; часть основы уже присутствует в коде.

Источник исследования Structura: commit a302ff6000f1513da89bb8c41d79f4616a9aaa67. Новый GPU/mesher benchmark в этом исследовании не выполнялся. Проверка данных и ацикличности графа не заменяет финальную hardware/visual приёмку. Форматы cache и библиотечные API следует pin перед внедрением; лицензии не аудированы.

XLSX: Overview, Shortlist, Matrix, Rankings, Roadmap, Benchmarks, Sources, Hardware, Legend. Формулы score и сводных чисел сохраняются. CSV/JSON содержат score, вычисленный для исходных весов; при изменении весов Excel экспортировать таблицу повторно.
