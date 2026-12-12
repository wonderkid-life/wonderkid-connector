"""Read stock Football Life appearance assets without writing files."""

import argparse
import json
import os
from pathlib import Path
import runpy
import struct
import sys
import unicodedata
import zlib


APPEARANCE = "common/character0/model/character/appearance/PlayerAppearance.bin"
BOOTS = "common/character0/model/character/boots/BootsList.bin"
MAX_ASSET = 4 * 1024 * 1024


def archive_path(game, archive):
    resolved = archive.resolve(strict=True)
    if not resolved.is_relative_to(game) or not resolved.is_file():
        raise ValueError("The CPK file points outside the game folder.")
    return resolved


def member_name(reader, row):
    return reader.path_of(row).replace("\\", "/").casefold()


def read_row(reader, file, size, base, row, member):
    offset, packed, unpacked = base + row["FileOffset"], row["FileSize"], row["ExtractSize"]
    if not (0 <= offset <= size and 0 < packed <= MAX_ASSET and offset + packed <= size
            and 0 < unpacked <= MAX_ASSET):
        raise ValueError("Invalid CPK file size: " + member)
    file.seek(offset)
    data = file.read(packed)
    if len(data) != packed:
        raise ValueError("Incomplete CPK file: " + member)
    if data.startswith(b"CRILAYLA"):
        if len(data) < 16 or struct.unpack_from("<I", data, 8)[0] + 256 != unpacked:
            raise ValueError("Invalid CPK CRILAYLA header: " + member)
        data = reader.crilayla(data)
    if len(data) != unpacked:
        raise ValueError("Invalid decompressed CPK file size: " + member)
    return data


def read_member(game, reader, archives, member):
    for archive in archives:
        with archive_path(game, archive).open("rb") as file:
            size = os.fstat(file.fileno()).st_size
            base, rows = reader.toc(file)
            matches = [row for row in rows if member_name(reader, row) == member.casefold()]
            if not matches:
                continue
            if len(matches) != 1:
                raise ValueError("Duplicate file entry in CPK: " + member)
            return read_row(reader, file, size, base, matches[0], member)
    raise ValueError("File not found in Football Life archives: " + member)


def open_game(game):
    helper = runpy.run_path(str(Path(__file__).with_name("extract-football-life.py")))
    game = Path(game).resolve(strict=True)
    seasons = list(reversed(helper["select_archives"](game)))
    return game, helper["_load_reader"](), seasons


def read_appearance(game):
    return read_member(*open_game(game), APPEARANCE)


def decode_records(data, record_size, maximum, label):
    if len(data) < 16 or data[3:8] != b"WESYS":
        raise ValueError(f"Invalid {label} database header")
    packed, size = struct.unpack_from("<II", data, 8)
    if packed != len(data) - 16 or not 0 < size <= maximum or size % record_size:
        raise ValueError(f"Invalid {label} database size")
    decoder = zlib.decompressobj()
    table = decoder.decompress(data[16:], size + 1)
    if len(table) != size or not decoder.eof or decoder.unused_data:
        raise ValueError(f"Invalid compressed {label} database")
    return table


def read_boot_assignments(game, model):
    if not 1 <= model <= 9999:
        raise ValueError("Invalid Football Life boot model ID")
    game, reader, seasons = open_game(game)
    catalog = read_member(game, reader, [game / "Data" / "dt10_x64.cpk"], "common/etc/pesdb/Boots.bin")
    record_size = 304
    records = decode_records(catalog, record_size, MAX_ASSET, "boot")
    if not any(struct.unpack_from("<H", records, start)[0] == model for start in range(0, len(records), record_size)):
        raise ValueError(f"Boot model {model} is missing from the installed Football Life catalog")
    model_path = f"asset/model/character/boots/k{model:04d}/#win/boots.fpk"
    with archive_path(game, game / "Data" / "dt33_g4.cpk").open("rb") as file:
        _, assets = reader.toc(file)
        if not any(member_name(reader, row) == model_path for row in assets):
            raise ValueError(f"Boot model {model} is missing from the installed Football Life assets")
    return read_member(game, reader, seasons, BOOTS)


def read_stadiums(game):
    data = read_member(*open_game(game), "common/etc/pesdb/Stadium.bin")
    record_size = 392
    table = decode_records(data, record_size, 1024 * record_size, "stadium")
    rows = []
    for offset in range(0, len(table), record_size):
        capacity_bits, stadium_id = struct.unpack_from("<IH", table, offset)
        name_field = table[offset + 189:offset + 370]
        if b"\0" not in name_field:
            raise ValueError("Invalid stadium model name")
        name = name_field.split(b"\0", 1)[0].decode("utf-8")
        # Sider's supported thumbnail folders use unaccented model names.
        folder = "".join(char for char in unicodedata.normalize("NFD", name) if not unicodedata.combining(char))
        rows.append({"id": stadium_id, "name": folder, "nominalCapacity": capacity_bits & 0x1ffff})
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", required=True)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--stadiums", action="store_true", help="Read stadium metadata from this installation")
    mode.add_argument("--boot", type=int, metavar="MODEL", help="Read player boot assignments after checking the selected model")
    args = parser.parse_args()
    try:
        if args.stadiums:
            print(json.dumps(read_stadiums(args.game)))
        elif args.boot is not None:
            sys.stdout.buffer.write(read_boot_assignments(args.game, args.boot))
        else:
            sys.stdout.buffer.write(read_appearance(args.game))
    except Exception as error:
        sys.stderr.reconfigure(encoding="utf-8")
        print(str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
