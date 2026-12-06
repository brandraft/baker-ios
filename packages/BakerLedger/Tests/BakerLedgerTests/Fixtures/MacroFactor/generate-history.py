"""Regenerate the synthetic diary and its independent expected IDs and day totals."""
import csv
from datetime import date, timedelta
import hashlib
import json
from pathlib import Path

directory = Path(__file__).parent
with (directory / "food-log.csv").open() as sample:
    header = next(csv.reader(sample))[:10]


def digest(canonical):
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()[:20]


def meal_id(day, minute, kind):
    return "mf1-" + digest(f"mf1|meal|{day}|{minute}|{kind}")


meals = []
foods = []
daily = {}
soup = 'Lentil, "red"\nsoup'
with (directory / "history.csv").open("w", encoding="utf-8-sig", newline="") as output:
    writer = csv.writer(output)
    writer.writerow(header)
    for index in range(32):
        day = (date(2032, 1, 15) + timedelta(days=index)).isoformat()
        rows = []
        for name, minute in [("Oats", 480), (soup, 720), ("Milk", 0)]:
            meals.append(meal_id(day, minute, "weighed"))
            if index == 0 or (index == 17 and name == "Oats"):
                foods.append("custom:mf1-" + digest(f"mf1|food|{name.lower()}|{day}|{minute}|0"))
        if index == 0:
            rows.append(["08:00", "Oats", "g", 3, 1, 4, 0, 1, 0])
        else:
            rows.append(["08:00", "Oats", "g", 100, 1, 130 if index < 17 else 155, 3, 22, 4])
        rows.append(["12:00 PM", soup, "bowl", 1, 200, 190, 6, 20, 14])
        rows.append(["12:00 AM", "Milk", "cup", 1, 250, 100, 4, 12, 4])
        if index == 1:
            rows.append(rows[0])
        if index == 4:
            rows.extend([
                ["08:00", "Juice", "cup", 0, 10, 40, 0, 10, 0],
                ["08:00", "Tea", "cup", 1, "", 0, 0, 0, 0],
                ["", "Lime", "g", 1, 1, 1, 0, 0, 0],
            ])
            for minute, kind in [(480, "row|0"), (480, "row|1"), ("notime", "0")]:
                meals.append(meal_id(day, minute, kind))
        writer.writerows([[day, *row] for row in rows])
        daily[day] = [sum(row[column] for row in rows) for column in range(5, 9)]

expected = {"meals": meals, "foods": foods, "daily": daily}
(directory / "history-expected.json").write_text(json.dumps(expected, indent=2) + "\n")
