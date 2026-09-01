#!/bin/bash
source "$(dirname "$0")/_env.sh"

bash pipelines/davegr_house_all.sh
bash pipelines/half_timbered_house_all.sh
bash pipelines/batch_stone_survey.sh
bash pipelines/batch_underground_survey.sh
bash pipelines/batch_nether_survey.sh
bash pipelines/batch_water_survey.sh
bash pipelines/batch_underwater_source_survey.sh
bash pipelines/batch_generator_survey.sh
bash pipelines/batch_castle_normal_survey.sh
