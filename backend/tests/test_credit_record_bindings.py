from decimal import Decimal
from uuid import uuid4

import pytest
from test_admin_academic_workspace import ROOT, command
from test_auth import auth_client as auth_client
from test_auth import auth_db as auth_db
from test_student_academic import ME, activation, requirement
from test_student_academic import academic_student as academic_student
from test_student_course_records import create

pytestmark = pytest.mark.integration


def table(e):
    a, b, total, unknown, row = [str(uuid4()) for _ in range(5)]
    doc = requirement(
        e,
        {
            "kind": "credit_table",
            "headers": [
                {"id": a, "label": "필수", "position": 0},
                {"id": b, "label": "선택", "position": 1},
                {
                    "id": total,
                    "label": "총계",
                    "position": 2,
                    "role": "total",
                    "aggregate_members": [a, b],
                },
                {"id": unknown, "label": "세부분류", "position": 3},
            ],
            "rows": [{"id": row, "label": "주전공"}],
            "cells": [
                {"row_id": row, "header_id": key, "state": "number", "value": "6"}
                for key in [a, b, total, unknown]
            ],
        },
    )
    return doc, a, b, total, unknown


def test_transcript_categories_count_without_pdf_course_links_and_preserve_snapshots(
    academic_student,
):
    e = academic_student
    doc, a, b, total, unknown = table(e)
    active = activation(e)
    url = ROOT + "/requirement-revisions/" + doc["id"] + "/record-bindings"
    body = command(expected_version=0, bindings={a: ["전공필수"], b: ["전공필수", "전공선택"]})
    response = e["c"].put(url, headers=e["admin"], json=body)
    assert response.status_code == 200, response.text
    assert e["c"].put(url, headers=e["admin"], json=body).json() == response.json()
    assert e["c"].get(ME + "academic-requirements", headers=e["student"]).json() == active
    completed = create(e, course_code="INTRANET-ONLY", category="전공필수", credits="3.125")
    create(e, course_code="K-OTHER", category="전공선택", credits="2.5")
    create(e, course_code="K-FAIL", category="전공필수", credits="4.5", completion="not_completed")
    create(e, course_code="K-PLAN", category="전공필수", credits="1.5", completion="planned")
    create(
        e, course_code="K-ONGOING", category="전공필수", credits="2.25", completion="in_progress"
    )

    def cells():
        r = e["c"].get(ME + "academic-credit-progress", headers=e["student"])
        assert r.status_code == 200, r.text
        assert r.json()["links"] == []
        return {x["header_id"]: x for x in r.json()["tables"][0]["cells"]}

    results = cells()
    assert Decimal(results[a]["earned"]) == Decimal("3.125")
    assert Decimal(results[total]["earned"]) == Decimal("5.625")
    assert Decimal(results[total]["planned"]) == Decimal("1.5")
    assert Decimal(results[total]["projected"]) == Decimal("7.125")
    assert Decimal(results[total]["in_progress"]) == Decimal("2.25")
    assert Decimal(results[total]["earned_with_in_progress"]) == Decimal("7.875")
    assert Decimal(results[total]["remaining"]) == Decimal("0.375")
    assert results[total]["status"] == "not_satisfied"
    assert results[unknown]["earned"] is None and results[unknown]["remaining"] is None
    assert results[unknown]["issues"] == ["transcript_subcategory_required"]
    changed = e["c"].patch(
        ME + "course-records/" + completed["id"],
        headers=e["student"],
        json={"expected_version": completed["version"], "completion": "not_completed"},
    )
    assert changed.status_code == 200, changed.text
    assert Decimal(cells()[total]["earned"]) == Decimal("2.5")
    # A genuine pair of completed attempts is not silently added twice.
    create(e, course_code="DUPLICATE", category="전공선택", credits="3")
    create(e, course_code="DUPLICATE", category="전공선택", credits="3")
    assert Decimal(cells()[total]["earned"]) == Decimal("2.5")
    assert cells()[total]["status"] == "needs_review"
    create(
        e,
        course_code="PF-UNKNOWN",
        category="전공필수",
        credits=None,
        grading_basis="pass_fail",
        completion="planned",
    )
    assert cells()[a]["planned"] is None
    assert cells()[total]["projected"] is None
    assert Decimal(cells()[total]["in_progress"]) == Decimal("2.25")
    create(
        e,
        course_code="PF-ONGOING",
        category="전공필수",
        credits=None,
        grading_basis="pass_fail",
        completion="in_progress",
    )
    assert cells()[total]["in_progress"] is None
    assert cells()[total]["earned_with_in_progress"] is None


def test_binding_scope_conflicts_unknown_headers_and_copy(academic_student):
    e = academic_student
    doc, a, b, total, unknown = table(e)
    url = ROOT + "/requirement-revisions/" + doc["id"] + "/record-bindings"
    assert e["c"].get(url, headers=e["student"]).status_code == 403
    assert (
        e["c"]
        .put(
            url, headers=e["student"], json=command(expected_version=0, bindings={a: ["전공필수"]})
        )
        .status_code
        == 403
    )
    invalid = e["c"].put(
        url,
        headers=e["admin"],
        json=command(expected_version=0, bindings={str(uuid4()): ["전공필수"]}),
    )
    assert invalid.status_code == 422, invalid.text
    saved = e["c"].put(
        url, headers=e["admin"], json=command(expected_version=0, bindings={a: ["전공필수"]})
    )
    assert saved.status_code == 200, saved.text
    assert (
        e["c"]
        .put(url, headers=e["admin"], json=command(expected_version=0, bindings={b: ["전공선택"]}))
        .status_code
        == 409
    )
    copied = e["c"].post(
        ROOT + "/requirement-revisions/" + doc["id"] + "/drafts",
        headers=e["admin"],
        json=command(expected_version=doc["version"]),
    )
    assert copied.status_code == 201, copied.text
    target = e["c"].get(
        ROOT + "/requirement-revisions/" + copied.json()["id"] + "/record-bindings",
        headers=e["admin"],
    )
    assert target.status_code == 200 and target.json()["bindings"] == {a: ["전공필수"]}


def test_courses_count_in_finer_columns_only_where_the_student_placed_them(academic_student):
    """교양필수·교양선택 alone cannot say 외국어 or 일반: the student places each course."""
    e = academic_student
    group, general, language, subtotal, major, row = [str(uuid4()) for _ in range(6)]
    doc = requirement(
        e,
        {
            "kind": "credit_table",
            "headers": [
                {"id": group, "label": "교양 과목", "position": 0, "role": "group"},
                {"id": general, "parent_id": group, "label": "일반", "position": 0},
                {"id": language, "parent_id": group, "label": "외국어", "position": 1},
                {
                    "id": subtotal,
                    "parent_id": group,
                    "label": "소계",
                    "position": 2,
                    "role": "subtotal",
                    "aggregate_members": [general, language],
                },
                {"id": major, "label": "전공", "position": 1},
            ],
            "rows": [{"id": row, "label": "주전공"}],
            "cells": [
                {"row_id": row, "header_id": key, "state": "number", "value": value}
                for key, value in [(general, "1"), (language, "4"), (subtotal, "5"), (major, "3")]
            ],
        },
    )
    activation(e)
    url = ROOT + "/requirement-revisions/" + doc["id"] + "/record-bindings"
    body = command(
        expected_version=0, bindings={subtotal: ["교양필수", "교양선택"], major: ["전공필수"]}
    )
    assert e["c"].put(url, headers=e["admin"], json=body).status_code == 200
    english = create(e, title="영어", category="교양필수", credits="2", area="교양 과목 › 외국어")
    create(e, title="독서", category="교양필수", credits="1", area=" 교양 과목 ›  일반 ")
    literature = create(e, title="문학", category="교양선택", credits="3")
    toeic = create(e, title="토익", category="교양선택", credits="2", completion="in_progress")
    stale = create(e, title="예전 칸", category="교양선택", credits="1", area="교양 과목 › 기타")
    create(e, title="자료구조", category="전공필수", credits="3", area="교양 과목 › 외국어")

    def table():
        r = e["c"].get(ME + "academic-credit-progress", headers=e["student"])
        assert r.status_code == 200, r.text
        return r.json()["tables"][0]

    def cells():
        return {x["header_id"]: x for x in table()["cells"]}

    both = ["교양필수", "교양선택"]
    assert table()["areas"] == [
        {"header_id": general, "path": "교양 과목 › 일반", "categories": both},
        {"header_id": language, "path": "교양 과목 › 외국어", "categories": both},
    ]
    results = cells()
    # Unplaced courses keep both finer columns under review; confirmed credits still show.
    assert Decimal(results[general]["earned"]) == Decimal("1")
    assert Decimal(results[language]["earned"]) == Decimal("2")
    assert results[general]["status"] == results[language]["status"] == "needs_review"
    assert results[general]["issues"] == results[language]["issues"] == []
    assert results[language]["in_progress"] is None
    reasons = {x["title"]: (x["state"], x["reason"]) for x in results[language]["evidence"]}
    assert reasons["문학"] == ("needs_review", "area_required")
    assert reasons["예전 칸"] == ("needs_review", "area_required")
    assert reasons["토익"] == ("excluded", "area_required")
    assert reasons["독서"] == ("excluded", "outside_column")
    assert reasons["자료구조"] == ("excluded", "outside_column")
    # The subtotal is bound to the transcript categories and never waits for placement.
    assert Decimal(results[subtotal]["earned"]) == Decimal("7")
    assert results[subtotal]["status"] == "satisfied"
    assert Decimal(results[major]["earned"]) == Decimal("3")

    def place(record, area):
        r = e["c"].patch(
            ME + "course-records/" + record["id"],
            headers=e["student"],
            json={"expected_version": record["version"], "area": area},
        )
        assert r.status_code == 200, r.text
        return r.json()

    place(literature, "교양 과목 › 일반")
    place(toeic, "교양 과목 › 외국어")
    stale = place(stale, "교양 과목 › 외국어")
    results = cells()
    assert Decimal(results[general]["earned"]) == Decimal("4")
    assert results[general]["status"] == "satisfied"
    assert Decimal(results[language]["earned"]) == Decimal("3")
    assert Decimal(results[language]["in_progress"]) == Decimal("2")
    assert Decimal(results[language]["remaining"]) == Decimal("1")
    assert results[language]["status"] == "not_satisfied"
    # An edit that does not send `area` (older apps) keeps the placement.
    kept = e["c"].patch(
        ME + "course-records/" + english["id"],
        headers=e["student"],
        json={"expected_version": english["version"], "grade": "A+"},
    )
    assert kept.status_code == 200 and kept.json()["area"] == "교양 과목 › 외국어"
    assert Decimal(cells()[language]["earned"]) == Decimal("3")
