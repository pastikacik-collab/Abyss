#!/usr/bin/env python3
"""Headless GDScript test & line-coverage runner for Abyss.

Stages an isolated temporary copy of the project (symlinking/junctioning heavy
assets and .godot/imported), instruments executable lines in scripts/**/*.gd,
runs all or one themed group of tests/gameplay/*_test.gd via Godot, and writes:
  - <out-dir>/lcov.info
  - <out-dir>/coverage.json
  - <out-dir>/summary.md
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

COV_TRACK_SOURCE = """extends RefCounted

static var hits: Dictionary = {}


static func h(file_path: String, line: int) -> void:
\tvar file_hits: Dictionary = hits.get(file_path, {})
\tfile_hits[line] = int(file_hits.get(line, 0)) + 1
\thits[file_path] = file_hits


static func flush(output_path: String) -> void:
\tif output_path.is_empty():
\t\treturn
\tvar file := FileAccess.open(output_path, FileAccess.WRITE)
\tif file != null:
\t\tfile.store_string(JSON.stringify(hits))
\t\tfile.close()
"""

TEST_GROUPS: dict[str, tuple[str, ...]] = {
    "weapons": ("firearm_test.gd", "projectile_physics_test.gd", "grenade_test.gd", "penetration_test.gd", "knife_test.gd", "hit_registration_test.gd"),
    "movement": ("player_jump_test.gd", "character_test.gd"),
    "inventory": ("item_container_test.gd", "spatial_inventory_test.gd", "inventory_service_test.gd", "hotbar_test.gd", "loot_service_test.gd", "equipment_test.gd"),
    "player-state": ("health_and_state_test.gd", "bleeding_test.gd", "armor_test.gd", "elimination_respawn_test.gd", "player_registry_test.gd"),
    "match-flow": ("match_director_test.gd", "team_deathmatch_test.gd", "tdm_rounds_test.gd", "extraction_service_test.gd", "zone_controller_test.gd", "map_test.gd", "tunnel_map_test.gd", "kotlina_map_test.gd"),
    "combat": ("combat_service_test.gd", "bots_test.gd"),
    "systems": ("network_and_ui_test.gd", "particle_effects_test.gd", "match_ui_test.gd", "main_menu_test.gd", "kill_feed_test.gd"),
}

SKIP_START_PREFIXES = (
    "elif ",
    "elif(",
    "else:",
    "and ",
    "or ",
    ")",
    "]",
    "}",
    ".",
    "@",
    "func ",
    "static func ",
    "class ",
    "extends ",
    "class_name ",
    "signal ",
    "enum ",
    "const ",
    "var ",
)

FUNC_DECL_RE = re.compile(r"^(static\s+)?func\s+[A-Za-z_][A-Za-z0-9_]*\s*\(")
MATCH_DECL_RE = re.compile(r"^match\b.*:\s*(?:#.*)?$")
CASE_ARM_RE = re.compile(r"^[^#].*:\s*(?:#.*)?$")


def count_brackets_and_strip_comment(line: str, in_multiline_str: str | None) -> tuple[int, str | None]:
    """Return net bracket delta outside strings/comments and updated multiline string state."""
    delta = 0
    i = 0
    n = len(line)
    in_str = in_multiline_str
    while i < n:
        ch = line[i]
        if in_str is not None:
            if len(in_str) == 3:
                if line[i : i + 3] == in_str:
                    in_str = None
                    i += 3
                    continue
                if ch == "\\":
                    i += 2
                    continue
                i += 1
                continue
            else:
                if ch == "\\":
                    i += 2
                    continue
                if ch == in_str:
                    in_str = None
                i += 1
                continue

        if ch == "#":
            break
        if line[i : i + 3] in ('"""', "'''"):
            in_str = line[i : i + 3]
            i += 3
            continue
        if ch in ('"', "'"):
            in_str = ch
            i += 1
            continue
        if ch in "([{":
            delta += 1
        elif ch in ")]}":
            delta -= 1
        i += 1

    # Single-line strings close at EOL in GDScript
    if in_str is not None and len(in_str) == 1:
        in_str = None
    return delta, in_str


def leading_tab_count(line: str) -> int:
    count = 0
    for ch in line:
        if ch == "\t":
            count += 1
        else:
            break
    return count


def instrument_gdscript(source: str, rel_path: str) -> tuple[str, list[int]]:
    """Instrument executable lines inside functions while preserving 1-based line numbers."""
    lines = source.splitlines(keepends=True)
    out_lines: list[str] = []
    instrumented_lines: list[int] = []

    paren_depth = 0
    in_multiline_str: str | None = None
    in_func = False
    func_indent = 0
    match_stack: list[int] = []
    prev_backslash = False

    for idx, raw_line in enumerate(lines, start=1):
        line_no_nl = raw_line.rstrip("\r\n")
        nl = raw_line[len(line_no_nl) :]
        stripped = line_no_nl.strip()
        tabs = leading_tab_count(line_no_nl)

        depth_before = paren_depth
        was_multiline_str = in_multiline_str is not None
        delta, in_multiline_str = count_brackets_and_strip_comment(line_no_nl, in_multiline_str)
        paren_depth = max(0, paren_depth + delta)
        ends_backslash = line_no_nl.rstrip().endswith("\\")

        is_blank_or_comment = stripped == "" or stripped.startswith("#")

        if depth_before == 0 and not was_multiline_str and not is_blank_or_comment:
            while match_stack and tabs <= match_stack[-1]:
                match_stack.pop()

            if FUNC_DECL_RE.match(stripped):
                in_func = True
                func_indent = tabs
                out_lines.append(raw_line)
                prev_backslash = ends_backslash
                continue

            if in_func and tabs <= func_indent:
                in_func = False
                match_stack.clear()

        should_instrument = (
            in_func
            and tabs > func_indent
            and depth_before == 0
            and not was_multiline_str
            and not prev_backslash
            and not is_blank_or_comment
            and not any(stripped.startswith(prefix) for prefix in SKIP_START_PREFIXES)
        )

        # Skip `var`/`const`? Note: local `var` inside functions IS executable if assigned,
        # so allow `var ` inside a function body (only skip top-level `var` via `in_func` check).
        if (
            in_func
            and tabs > func_indent
            and depth_before == 0
            and not was_multiline_str
            and not prev_backslash
            and not is_blank_or_comment
            and stripped.startswith("var ")
        ):
            should_instrument = True

        # Handle match blocks: record match indent and skip case pattern headers
        if should_instrument and match_stack and tabs == match_stack[-1] + 1 and CASE_ARM_RE.match(stripped):
            should_instrument = False

        if in_func and depth_before == 0 and not was_multiline_str and MATCH_DECL_RE.match(stripped):
            match_stack.append(tabs)

        if should_instrument:
            indent_prefix = "\t" * tabs
            body = line_no_nl[tabs:]
            out_lines.append(f'{indent_prefix}preload("res://_cov_track.gd").h("{rel_path}", {idx}); {body}{nl}')
            instrumented_lines.append(idx)
        else:
            out_lines.append(raw_line)

        prev_backslash = ends_backslash

    return "".join(out_lines), instrumented_lines


def link_or_copy_dir(src: Path, dst: Path) -> None:
    if dst.exists() or dst.is_symlink():
        return
    try:
        os.symlink(src, dst, target_is_directory=True)
        return
    except OSError:
        pass
    if os.name == "nt":
        res = subprocess.run(
            ["cmd", "/c", "mklink", "/J", str(dst), str(src)],
            capture_output=True,
            text=True,
        )
        if res.returncode == 0:
            return
    shutil.copytree(src, dst)


def stage_project(project_root: Path, temp_root: Path) -> dict[str, list[int]]:
    """Copy code/scenes/tests to temp_root, link heavy assets, and instrument scripts."""
    for item_name in ("project.godot", "icon.svg"):
        src = project_root / item_name
        if src.exists():
            shutil.copy2(src, temp_root / item_name)

    for copy_dir in ("scenes", "tests", "resources"):
        src = project_root / copy_dir
        if src.exists():
            shutil.copytree(src, temp_root / copy_dir)

    for link_dir in ("assets", "audio", "addons"):
        src = project_root / link_dir
        if src.exists():
            link_or_copy_dir(src, temp_root / link_dir)

    # Stage .godot lightly so imported assets work without mutating repo .godot
    godot_src = project_root / ".godot"
    if godot_src.exists():
        godot_dst = temp_root / ".godot"
        godot_dst.mkdir(parents=True, exist_ok=True)
        for child in godot_src.iterdir():
            if child.name == "imported" and child.is_dir():
                link_or_copy_dir(child, godot_dst / child.name)
            elif child.is_file():
                shutil.copy2(child, godot_dst / child.name)

    # Write _cov_track.gd
    (temp_root / "_cov_track.gd").write_text(COV_TRACK_SOURCE, encoding="utf-8")

    # Hook coverage flush into temp copy of tests/test_case.gd
    test_case_path = temp_root / "tests" / "test_case.gd"
    if test_case_path.exists():
        tc_text = test_case_path.read_text(encoding="utf-8")
        tc_text = tc_text.replace(
            "func finish() -> void:\n",
            'func finish() -> void:\n\tpreload("res://_cov_track.gd").flush(OS.get_environment("ABYSS_COV_OUT"))\n',
            1,
        )
        test_case_path.write_text(tc_text, encoding="utf-8")

    # Copy and instrument scripts/**/*.gd
    scripts_src = project_root / "scripts"
    scripts_dst = temp_root / "scripts"
    shutil.copytree(scripts_src, scripts_dst)

    tracked_lines: dict[str, list[int]] = {}
    for gd_file in sorted(scripts_dst.rglob("*.gd")):
        rel_path = gd_file.relative_to(temp_root).as_posix()
        original = gd_file.read_text(encoding="utf-8")
        instrumented, line_nums = instrument_gdscript(original, rel_path)
        gd_file.write_text(instrumented, encoding="utf-8")
        tracked_lines[rel_path] = line_nums

    return tracked_lines


def format_ranges(lines: list[int]) -> str:
    if not lines:
        return "—"
    ranges: list[str] = []
    start = prev = lines[0]
    for ln in lines[1:]:
        if ln == prev + 1:
            prev = ln
        else:
            ranges.append(f"{start}" if start == prev else f"{start}–{prev}")
            start = prev = ln
    ranges.append(f"{start}" if start == prev else f"{start}–{prev}")
    if len(ranges) > 8:
        return ", ".join(ranges[:8]) + f" (+{len(ranges) - 8} more)"
    return ", ".join(ranges)


def write_reports(
    out_dir: Path,
    tracked_lines: dict[str, list[int]],
    merged_hits: dict[str, dict[int, int]],
    test_results: list[tuple[str, bool]],
) -> tuple[float, str]:
    out_dir.mkdir(parents=True, exist_ok=True)

    lcov_chunks: list[str] = []
    file_stats: list[dict[str, object]] = []
    total_lines = 0
    total_hit = 0

    for rel_path in sorted(tracked_lines.keys()):
        lines = tracked_lines[rel_path]
        hits = merged_hits.get(rel_path, {})
        lf = len(lines)
        lh = sum(1 for ln in lines if hits.get(ln, 0) > 0)
        uncovered = [ln for ln in lines if hits.get(ln, 0) == 0]
        pct = (lh / lf * 100.0) if lf > 0 else 100.0
        total_lines += lf
        total_hit += lh

        lcov_chunks.append("TN:\n")
        lcov_chunks.append(f"SF:{rel_path}\n")
        for ln in lines:
            lcov_chunks.append(f"DA:{ln},{hits.get(ln, 0)}\n")
        lcov_chunks.append(f"LF:{lf}\n")
        lcov_chunks.append(f"LH:{lh}\n")
        lcov_chunks.append("end_of_record\n")

        file_stats.append(
            {
                "file": rel_path,
                "covered": lh,
                "total": lf,
                "percent": round(pct, 2),
                "uncovered_lines": uncovered,
            }
        )

    overall_pct = (total_hit / total_lines * 100.0) if total_lines > 0 else 100.0

    (out_dir / "lcov.info").write_text("".join(lcov_chunks), encoding="utf-8")
    (out_dir / "coverage.json").write_text(
        json.dumps(
            {
                "total_covered": total_hit,
                "total_lines": total_lines,
                "percent": round(overall_pct, 2),
                "tests": [{"name": name, "passed": ok} for name, ok in test_results],
                "files": file_stats,
            },
            indent=2,
        ),
        encoding="utf-8",
    )

    passed_count = sum(1 for _, ok in test_results if ok)
    md_lines = [
        "## Abyss GDScript Test & Coverage Report",
        "",
        f"**Tests:** {passed_count}/{len(test_results)} passed  ",
        f"**Line Coverage:** **{overall_pct:.1f}%** ({total_hit} / {total_lines} executable lines)",
        "",
        "| Script | Coverage | Lines (Hit / Total) | Uncovered Lines |",
        "| :--- | ---: | ---: | :--- |",
    ]
    for entry in sorted(file_stats, key=lambda item: (float(item["percent"]), str(item["file"]))):
        pct = float(entry["percent"])
        cov = int(entry["covered"])
        tot = int(entry["total"])
        uncov = format_ranges(list(entry["uncovered_lines"]))  # type: ignore[arg-type]
        md_lines.append(f"| `{entry['file']}` | {pct:.1f}% | {cov} / {tot} | {uncov} |")

    md_text = "\n".join(md_lines) + "\n"
    (out_dir / "summary.md").write_text(md_text, encoding="utf-8")
    return overall_pct, md_text


def run_suite(args: argparse.Namespace) -> int:
    project_root = Path(args.project).resolve()
    out_dir = Path(args.out_dir)
    if not out_dir.is_absolute():
        out_dir = project_root / out_dir

    if args.group:
        selected_tests = TEST_GROUPS[args.group]
        test_files = sorted(
            (project_root / "tests" / "gameplay" / test_name)
            for test_name in selected_tests
            if (project_root / "tests" / "gameplay" / test_name).is_file()
        )
    else:
        test_files = sorted((project_root / "tests" / "gameplay").glob("*_test.gd"))
    if not test_files:
        print("No test files found under tests/gameplay/*_test.gd", file=sys.stderr)
        return 1

    temp_ctx = tempfile.TemporaryDirectory(prefix="abyss_cov_")
    temp_root = Path(temp_ctx.name)
    try:
        tracked_lines = stage_project(project_root, temp_root)

        merged_hits: dict[str, dict[int, int]] = {}
        test_results: list[tuple[str, bool]] = []
        all_passed = True

        for idx, test_file in enumerate(test_files):
            rel_test = test_file.relative_to(project_root).as_posix()
            cov_json = temp_root / f"cov_{idx}.json"
            env = os.environ.copy()
            env["ABYSS_COV_OUT"] = str(cov_json)

            print(f"Running {rel_test} ...")
            proc = subprocess.run(
                [args.godot, "--headless", "--path", str(temp_root), "--script", rel_test],
                env=env,
                timeout=60,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
            )
            if proc.stdout:
                print(proc.stdout.rstrip())
            if proc.stderr:
                print(proc.stderr.rstrip(), file=sys.stderr)

            passed = proc.returncode == 0
            test_results.append((rel_test, passed))
            if not passed:
                all_passed = False

            if cov_json.exists():
                raw_hits = json.loads(cov_json.read_text(encoding="utf-8"))
                for file_path, line_map in raw_hits.items():
                    dst_map = merged_hits.setdefault(file_path, {})
                    for line_str, count in line_map.items():
                        ln = int(line_str)
                        dst_map[ln] = dst_map.get(ln, 0) + int(count)

        overall_pct, md_text = write_reports(out_dir, tracked_lines, merged_hits, test_results)
        print(f"\nCoverage: {overall_pct:.1f}% -> {out_dir / 'lcov.info'}")

        if args.summary_file:
            summary_path = Path(args.summary_file)
            summary_path.parent.mkdir(parents=True, exist_ok=True)
            with summary_path.open("a", encoding="utf-8") as fh:
                fh.write(md_text)

        if not all_passed:
            return 1
        if overall_pct < args.min_coverage:
            print(
                f"Coverage {overall_pct:.1f}% is below minimum threshold {args.min_coverage:.1f}%",
                file=sys.stderr,
            )
            return 1
        return 0
    finally:
        if args.keep_temp:
            print(f"Kept temporary instrumented project at: {temp_root}")
        else:
            for link_path in (temp_root / "assets", temp_root / ".godot" / "imported"):
                if link_path.is_symlink():
                    link_path.unlink()
                elif link_path.is_dir():
                    try:
                        # Remove Windows junction without recursing into target
                        os.rmdir(link_path)
                    except OSError:
                        pass
            temp_ctx.cleanup()


def main() -> int:
    parser = argparse.ArgumentParser(description="Run Abyss GDScript tests with line coverage.")
    parser.add_argument("--godot", default=os.environ.get("GODOT_BIN", "godot"))
    parser.add_argument("--project", default=".")
    parser.add_argument("--out-dir", default="coverage")
    parser.add_argument("--summary-file", default="")
    parser.add_argument("--min-coverage", type=float, default=0.0)
    parser.add_argument("--group", choices=sorted(TEST_GROUPS), help="Run only the selected themed test group.")
    parser.add_argument("--keep-temp", action="store_true")
    return run_suite(parser.parse_args())


if __name__ == "__main__":
    sys.exit(main())
