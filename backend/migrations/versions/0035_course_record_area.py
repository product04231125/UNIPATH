"""수강 기록에 학점표 세부 영역(예: 교양 과목 › 선택 › 외국어)을 저장.

성적표 이수구분(교양필수·교양선택)보다 학교 학점표 칸이 더 잘게 나뉠 때, 학생이 과목마다
들어갈 칸을 고른다. 빈 값은 아직 고르지 않은 것으로, 기존 기록은 모두 빈 값으로 시작한다.

Revision ID: 0035_course_record_area
Revises: 0034_academic_stage_saved_kinds
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0035_course_record_area"
down_revision: str | Sequence[str] | None = "0034_academic_stage_saved_kinds"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "personal_course_records",
        sa.Column("area", sa.String(256), nullable=False, server_default=""),
    )


def downgrade() -> None:
    op.drop_column("personal_course_records", "area")
