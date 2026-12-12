"""Read the three Football Life database tables without changing the game.

python tools/extract-football-life.py --game GAME --output OUTPUT

Progress goes to stderr; successful stdout is one JSON object. This wrapper
uses the vendored Mod Studio CPK reader and never extracts an entire archive.
"""

import argparse
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile


TABLE_PATHS = (
    "common/etc/pesdb/Team.bin",
    "common/etc/pesdb/Player.bin",
    "common/etc/pesdb/PlayerAssignment.bin",
)
_CANONICAL_TABLES = {name.casefold(): name for name in TABLE_PATHS}
_TABLE_BASENAMES = {Path(name).name.casefold() for name in TABLE_PATHS}
_SEASON_ARCHIVE = re.compile(r"^data_s(\d{4})(\d*)([a-z]*)\.cpk$", re.IGNORECASE)
_EXTRA_ARCHIVE = re.compile(r"^data_extra.*\.cpk$", re.IGNORECASE)


class ExtractionError(ValueError):
    pass


def archive_sort_key(name):
    """Base season, numeric update, alphabetic suffix; extra archives last."""
    match = _SEASON_ARCHIVE.fullmatch(name)
    if match:
        season, update, suffix = match.groups()
        return (0, int(season), int(update or 0), suffix.casefold(), name.casefold())
    if _EXTRA_ARCHIVE.fullmatch(name):
        return (1, 0, 0, "", name.casefold())
    raise ExtractionError("Unsupported CPK archive name: %s" % name)


def select_archives(game):
    game = Path(game)
    download = game / "download"
    if not download.is_dir():
        raise ExtractionError("The download directory was not found in the game folder: %s" % download)
    archives = [entry for entry in download.iterdir() if entry.is_file()
                and (_SEASON_ARCHIVE.fullmatch(entry.name) or _EXTRA_ARCHIVE.fullmatch(entry.name))]
    if (game / "FL_2027.exe").is_file():
        if (game / "FL_2026.exe").is_file():
            raise ExtractionError("Select a folder containing only one Football Life installation.")
        # FL27's updates share the 2627 season. Older CPKs can survive an in-place upgrade.
        season_files = [entry for entry in archives
                        if (match := _SEASON_ARCHIVE.fullmatch(entry.name)) and match.group(1) == "2627"]
        if not season_files:
            raise ExtractionError("No FL27 season database archives were found in the download directory.")
        archives = season_files + [entry for entry in archives if _EXTRA_ARCHIVE.fullmatch(entry.name)]
    if not archives:
        raise ExtractionError("No data_s or data_extra CPK archives were found in the download directory.")
    return sorted(archives, key=lambda entry: archive_sort_key(entry.name))


def normalise_table_member(name):
    """Return the exact allowed destination, rejecting Windows/POSIX escapes."""
    if not isinstance(name, str) or not name or "\x00" in name:
        raise ExtractionError("The CPK file path is invalid.")
    slashed = name.replace("\\", "/")
    if slashed.startswith("/") or ":" in slashed or slashed.endswith("/"):
        raise ExtractionError("Absolute or invalid file path in CPK: %s" % name)
    components = slashed.split("/")
    if ".." in components:
        raise ExtractionError("A CPK file path cannot traverse to a parent directory: %s" % name)
    normalized = "/".join(part for part in components if part and part != ".")
    canonical = _CANONICAL_TABLES.get(normalized.casefold())
    if canonical is None:
        raise ExtractionError("The CPK filter matches an unexpected file: %s" % name)
    return canonical


def select_table_members(names):
    """Validate *every* row that the reader's substring filter would select.

    Passing a full path to cpkread.extract still performs a substring match.
    Thus 'evil/common/etc/pesdb/Team.bin.backup' must also be checked before
    calling it, even though it is not one of our requested table basenames.
    """
    names = list(names)
    selected = {}
    for name in names:
        if not isinstance(name, str):
            raise ExtractionError("The CPK file list is invalid.")
        basename = name.replace("\\", "/").rsplit("/", 1)[-1].casefold()
        if basename not in _TABLE_BASENAMES:
            continue
        try:
            selected[name] = normalise_table_member(name)
        except ExtractionError:
            # A same-named table elsewhere is not selected, but unsafe paths
            # naming one of our tables must never be normalized into safety.
            slashed = name.replace("\\", "/")
            if (".." in slashed.split("/") or slashed.startswith("/")
                    or ":" in slashed or "\x00" in slashed):
                raise
    parts = tuple(selected)
    for name in names:
        if parts and any(part in name for part in parts):
            normalise_table_member(name)
    return selected


def _inside(candidate, root):
    try:
        candidate.relative_to(root)
        return True
    except ValueError:
        return False


def validate_output(game, output):
    game = Path(game).resolve()
    output = Path(output).resolve()
    if not game.is_dir():
        raise ExtractionError("Game folder not found: %s" % game)
    if _inside(output, game):
        raise ExtractionError("The output folder cannot be inside the game folder; game files must remain read-only.")
    for name in TABLE_PATHS:
        destination = (output / name).resolve()
        if not _inside(destination, output) or _inside(destination, game):
            raise ExtractionError("The output file points outside the selected folder or into the game folder: %s" % name)
    return game, output


def _load_reader():
    source = Path(__file__).resolve().parent / "vendor" / "cpk" / "cpkread.py"
    if not source.is_file():
        raise ExtractionError("CPK reader not found: %s" % source)
    spec = importlib.util.spec_from_file_location("wonderkid_cpk_reader", source)
    module = importlib.util.module_from_spec(spec)
    previous = sys.dont_write_bytecode
    try:
        sys.dont_write_bytecode = True
        spec.loader.exec_module(module)
    finally:
        sys.dont_write_bytecode = previous
    return module


def extract_tables(game, output, reader=None, progress=None):
    game, output = validate_output(game, output)
    archives = select_archives(game)
    reader = reader if reader is not None else _load_reader()
    progress = progress if progress is not None else (lambda line: print(line, file=sys.stderr, flush=True))
    inspected = []
    sources = {}
    final_members = {}
    # Preflight all TOCs before writing any archive contents.
    for archive in archives:
        progress("CPK okunuyor: %s" % archive.name)
        names = list(reader.names(str(archive)))
        selected = select_table_members(names)
        expected_count = sum(1 for name in names if selected and any(part in name for part in selected))
        inspected.append((archive, selected, expected_count))
        for member, canonical in selected.items():
            sources[canonical] = archive.name
            final_members[canonical] = member
    missing = [name for name in TABLE_PATHS if name not in sources]
    if missing:
        raise ExtractionError("Required database tables were not found: %s" % ", ".join(missing))

    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".football-life-extract-", dir=str(output)) as temporary:
        staging = Path(temporary).resolve()
        if not _inside(staging, output) or _inside(staging, game):
            raise ExtractionError("The temporary output folder is not in a safe location.")
        raw = staging / "raw"
        raw.mkdir()
        for archive, selected, expected_count in inspected:
            if selected:
                progress("Extracting tables: %s" % archive.name)
                written = reader.extract(str(archive), str(raw), parts=tuple(selected), log=progress)
                if written != expected_count:
                    raise ExtractionError("The expected number of tables could not be extracted from the archive: %s" % archive.name)
        prepared = []
        for canonical in TABLE_PATHS:
            # cpkread replaces '/' using the host separator but preserves '\\'.
            # Looking up the original spelling also supports Windows-style paths
            # on other hosts; only canonical paths are published to the output.
            extracted = raw / final_members[canonical].replace("/", os.sep)
            if not extracted.is_file():
                raise ExtractionError("The extracted table could not be read: %s" % canonical)
            normalized = staging / "tables" / canonical
            normalized.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(extracted, normalized)
            prepared.append((normalized, output / canonical))
        # Repeat the resolved destination check after extraction, before publish.
        validate_output(game, output)
        for normalized, destination in prepared:
            destination.parent.mkdir(parents=True, exist_ok=True)
            os.replace(str(normalized), str(destination))
    return {"schemaVersion": 1, "game": str(game), "output": str(output),
            "archives": [archive.name for archive in archives],
            "files": list(TABLE_PATHS), "sources": sources}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", required=True, help="Football Life installation folder")
    parser.add_argument("--output", required=True, help="An output directory outside the game folder")
    arguments = parser.parse_args(argv)
    try:
        report = extract_tables(arguments.game, arguments.output)
    except Exception as error:
        print("Could not extract Football Life tables: %s" % error, file=sys.stderr, flush=True)
        return 1
    print(json.dumps(report, ensure_ascii=False), flush=True)
    return 0


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8")
    sys.exit(main())
