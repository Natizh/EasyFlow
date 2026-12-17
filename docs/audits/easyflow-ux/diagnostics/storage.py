"""Synthetic SQLite projection, independent of GRDB and app data."""
import sqlite3, tempfile
from pathlib import Path
with tempfile.TemporaryDirectory() as folder:
    path = Path(folder)/'probe.db'
    with sqlite3.connect(path) as db:
        db.executescript('CREATE TABLE task(id INTEGER PRIMARY KEY, completedAt INTEGER); CREATE TABLE step(id INTEGER PRIMARY KEY, mainTaskID INTEGER, deletedAt INTEGER, title TEXT);')
        value = "📝 e\u0301\n" * 250
        for count in (0,100,10000):
            with db:
                db.execute("DELETE FROM step")
                db.execute("DELETE FROM task")
                db.executemany("INSERT INTO task VALUES (?,?)", ((i, i if i>=10 else None) for i in range(count)))
                db.execute("INSERT INTO step SELECT id,id,NULL,? FROM task",(value,))
            all_rows = db.execute("SELECT * FROM step WHERE deletedAt IS NULL ORDER BY mainTaskID,id").fetchall()
            active = db.execute("SELECT count(*) FROM step JOIN task ON task.id=step.mainTaskID WHERE completedAt IS NULL AND deletedAt IS NULL").fetchone()[0]
            print(count,len(all_rows),active)
            assert len(all_rows)==count and active==min(count,10)
        try:
            with db:
                db.execute("DELETE FROM step")
                raise ValueError()
        except ValueError:
            pass
    db.close()
    with sqlite3.connect(path) as db:
        assert db.execute("SELECT count(*) FROM step WHERE title=?",(value,)).fetchone()[0]==10000
        print("rollback + reopen OK")

# Compare the live predicates against the historical query on indexed synthetic data.
from time import perf_counter
from statistics import median
with sqlite3.connect(':memory:') as db:
    db.executescript("""
      CREATE TABLE mainTask(id INTEGER PRIMARY KEY, completedAt INTEGER, deletedAt INTEGER);
      CREATE TABLE taskStep(id INTEGER PRIMARY KEY, mainTaskID INTEGER, deletedAt INTEGER, sortIndex INTEGER, title TEXT);
      CREATE TABLE workspaceNote(id INTEGER PRIMARY KEY, mainTaskID INTEGER, deletedAt INTEGER);
      CREATE TABLE noteAttachment(id INTEGER PRIMARY KEY, noteID INTEGER);
      CREATE INDEX step_order ON taskStep(mainTaskID,deletedAt,sortIndex);
      CREATE INDEX note_order ON workspaceNote(mainTaskID,deletedAt);
      CREATE INDEX attachment_order ON noteAttachment(noteID);
    """)
    db.executemany("INSERT INTO mainTask VALUES (?, ?, NULL)", ((i, i if i >= 10 else None) for i in range(10000)))
    db.execute("INSERT INTO taskStep SELECT id,id,NULL,0,? FROM mainTask",("Synthetic text 📝"*32,))
    db.execute("INSERT INTO workspaceNote SELECT id,id,NULL FROM mainTask")
    db.execute("INSERT INTO workspaceNote VALUES (10000,NULL,NULL),(10001,NULL,1)")
    db.execute("INSERT INTO noteAttachment SELECT id,id FROM workspaceNote")
    db.execute("UPDATE mainTask SET deletedAt=1 WHERE id=9")
    active_ids = "SELECT id FROM mainTask WHERE deletedAt IS NULL AND completedAt IS NULL"
    visible = f"deletedAt IS NULL AND (mainTaskID IS NULL OR mainTaskID IN ({active_ids}))"
    notes = db.execute(f"SELECT id FROM workspaceNote WHERE {visible}").fetchall()
    images = db.execute(f"SELECT id FROM noteAttachment WHERE noteID IN (SELECT id FROM workspaceNote WHERE {visible})").fetchall()
    assert sorted(notes) == sorted(images) == [(i,) for i in range(9)] + [(10000,)]
    for clause, expected in (("",10000), (f" AND mainTaskID IN ({active_ids})",9)):
        samples = []
        for _ in range(11):
            start = perf_counter()
            rows = db.execute(f"SELECT * FROM taskStep WHERE deletedAt IS NULL{clause} ORDER BY mainTaskID,sortIndex,id").fetchall()
            samples.append(perf_counter()-start)
            assert len(rows) == expected
            del rows
        print("step rows",expected,"median ms",round(1000*median(samples),3))
