"""Mostra le spese e il totale di ogni categoria."""

from archivio import Archivio, Spesa

ESEMPI = [
    Spesa("Affitto", "casa", 650.0),
    Spesa("Bolletta della luce", "casa", 82.4),
    Spesa("Mercato", "cibo", 37.15),
    Spesa("Pizza", "cibo", 18.5),
    Spesa("Treno", "viaggi", 24.9),
]


def main() -> None:
    archivio = Archivio()
    if not archivio.elenco():
        for spesa in ESEMPI:
            archivio.aggiungi(spesa)

    for categoria, totale in archivio.riepilogo().items():
        print(f"{categoria:<10} {totale:>8.2f} €")
    print(f"{'Totale':<10} {archivio.totale():>8.2f} €")
    archivio.chiudi()


if __name__ == "__main__":
    main()
