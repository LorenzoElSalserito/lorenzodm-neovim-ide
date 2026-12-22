"""Archivio delle spese, salvato in un file SQLite."""

import sqlite3
from dataclasses import dataclass


@dataclass
class Spesa:
    descrizione: str
    categoria: str
    importo: float


class Archivio:
    def __init__(self, percorso: str = "spese.db") -> None:
        self.db = sqlite3.connect(percorso)
        self.db.execute(
            "CREATE TABLE IF NOT EXISTS spese ("
            "id INTEGER PRIMARY KEY, descrizione TEXT, categoria TEXT, importo REAL)"
        )

    def aggiungi(self, spesa: Spesa) -> None:
        self.db.execute(
            "INSERT INTO spese (descrizione, categoria, importo) VALUES (?, ?, ?)",
            (spesa.descrizione, spesa.categoria, spesa.importo),
        )
        self.db.commit()

    def elenco(self) -> list[Spesa]:
        righe = self.db.execute("SELECT descrizione, categoria, importo FROM spese")
        return [Spesa(*riga) for riga in righe]

    def totale(self) -> float:
        return sum(spesa.importo for spesa in self.elenco())

    def riepilogo(self) -> dict[str, float]:
        totali: dict[str, float] = {}
        for spesa in self.elenco():
            totali[spesa.categoria] = totali.get(spesa.categoria, 0) + spesa.importo
        return totali

    def chiudi(self) -> None:
        self.db.close()
