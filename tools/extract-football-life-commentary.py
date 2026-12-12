"""Read English commentary-name menus from the local Football Life installation."""

import argparse
import base64
import json
from pathlib import Path
import runpy
import sys


MEMBERS = {
    "player": "common/sound/menu/edit/EditPlayerName_ENG.bin",
    "team": "common/sound/menu/edit/EditTeamName_ENG.bin",
}
MAX_CATALOG = 4 * 1024 * 1024


def read_catalogues(game, roots=()):
    helper = runpy.run_path(str(Path(__file__).with_name("extract-football-life-appearance.py")))
    game, reader, archives = helper["open_game"](game)
    archives.append(game / "Data" / "dt40_all.cpk")
    # The catalog describes the installed English commentary pack. Do not
    # claim a menu name guarantees audio in a different commentary language.
    for name in ("dt41_eng_all.cpk", "dt43_eng_all.cpk"):
        helper["archive_path"](game, game / "Data" / name)
    result = {"schemaVersion": 1, "language": "ENG", "files": {}}
    for kind, member in MEMBERS.items():
        data = None
        for root in roots:
            root = Path(root).resolve(strict=True)
            file = (root / member).resolve()
            if not file.is_relative_to(root):
                raise ValueError("The commentary-name list points outside the LiveCPK root.")
            if file.is_file():
                if not 0 < file.stat().st_size <= MAX_CATALOG:
                    raise ValueError("The commentary-name list size is invalid.")
                data = file.read_bytes()
                break
        if data is None:
            data = helper["read_member"](game, reader, archives, member)
        if not 0 < len(data) <= MAX_CATALOG:
            raise ValueError("The commentary-name list size is invalid.")
        result["files"][kind] = base64.b64encode(data).decode("ascii")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", required=True)
    parser.add_argument("--roots", default="[]")
    args = parser.parse_args()
    roots = json.loads(args.roots)
    if not isinstance(roots, list) or any(not isinstance(root, str) for root in roots):
        raise ValueError("The LiveCPK root list is invalid.")
    print(json.dumps(read_catalogues(args.game, roots)))


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print("Could not read Football Life commentary names: " + str(error), file=sys.stderr)
        sys.exit(1)
