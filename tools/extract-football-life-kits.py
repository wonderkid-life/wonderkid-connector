"""Read selected Football Life uniform assets as bounded base64 JSON without extracting to disk."""

import argparse
import base64
import json
import os
from pathlib import Path
import runpy
import struct
import sys


UNIFORM_DIR = "common/character0/model/character/uniform/team"
UNIFORM_ARCHIVE = f"{UNIFORM_DIR}/UniformParameter.bin"
KIT_SLOTS = ("1st", "2nd", "GK1st")
MAX_ARCHIVE_ASSET = 8 * 1024 * 1024
MAX_KIT_ASSET = 8192


def read_kit_assets(game, teams):
    helper = runpy.run_path(str(Path(__file__).with_name("extract-football-life.py")))
    game = Path(game).resolve(strict=True)
    archives = helper["select_archives"](game)
    base = game / "Data" / "dt34_g4.cpk"
    if base.is_file():
        archives.insert(0, base)
    reader = helper["_load_reader"]()
    requested = {UNIFORM_ARCHIVE.casefold(): UNIFORM_ARCHIVE}
    for team in teams:
        for slot in KIT_SLOTS:
            for suffix in ("", "_realUni"):
                filename = f"{UNIFORM_DIR}/{team}/{team}_DEF_{slot}{suffix}.bin"
                requested[filename.casefold()] = filename
    assets = {}

    # Later game archives replace earlier members. Walk them backward and read
    # each exact path at most once. Preserve both plain and licensed evidence.
    for archive in reversed(archives):
        resolved = archive.resolve(strict=True)
        if not resolved.is_relative_to(game) or not resolved.is_file():
            raise ValueError("The CPK file points outside the game folder.")
        with resolved.open("rb") as file:
            size = os.fstat(file.fileno()).st_size
            content, rows = reader.toc(file)
            seen = set()
            for row in rows:
                member = reader.path_of(row).replace("\\", "/").casefold()
                name = requested.get(member)
                if name is None:
                    continue
                if name in seen:
                    raise ValueError(f"Duplicate CPK kit file: {name}")
                seen.add(name)
                if name in assets:
                    continue
                limit = MAX_ARCHIVE_ASSET if name == UNIFORM_ARCHIVE else MAX_KIT_ASSET
                at, packed, unpacked = content + row["FileOffset"], row["FileSize"], row["ExtractSize"]
                if not (0 <= at <= size and 0 < packed <= limit and at + packed <= size
                        and 0 < unpacked <= limit):
                    raise ValueError(f"Invalid CPK kit file size: {name}")
                file.seek(at)
                data = file.read(packed)
                if len(data) != packed:
                    raise ValueError(f"Incomplete CPK kit file: {name}")
                if data.startswith(b"CRILAYLA"):
                    if len(data) < 16 or struct.unpack_from("<I", data, 8)[0] + 256 != unpacked:
                        raise ValueError(f"Invalid CRILAYLA kit file: {name}")
                    data = reader.crilayla(data)
                if len(data) != unpacked:
                    raise ValueError(f"Invalid extracted kit file size: {name}")
                assets[name] = base64.b64encode(data).decode("ascii")
    return assets


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", required=True)
    parser.add_argument("--team", type=int, action="append", required=True)
    args = parser.parse_args()
    if len(args.team) != 2 or len(set(args.team)) != 2 or not all(1 <= team <= 16383 for team in args.team):
        parser.error("Two distinct plain-kit team IDs are required.")
    try:
        print(json.dumps(read_kit_assets(args.game, args.team), separators=(",", ":")))
    except Exception as error:
        print(str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.stderr.reconfigure(encoding="utf-8")
    sys.exit(main())
