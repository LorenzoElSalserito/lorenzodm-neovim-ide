import unittest

from archivio import Archivio, Spesa


class TestArchivio(unittest.TestCase):
    def setUp(self) -> None:
        self.archivio = Archivio(":memory:")
        self.archivio.aggiungi(Spesa("Affitto", "casa", 650.0))
        self.archivio.aggiungi(Spesa("Luce", "casa", 82.4))
        self.archivio.aggiungi(Spesa("Pizza", "cibo", 18.5))

    def tearDown(self) -> None:
        self.archivio.chiudi()

    def test_totale(self) -> None:
        self.assertAlmostEqual(self.archivio.totale(), 750.9)

    def test_riepilogo(self) -> None:
        riepilogo = self.archivio.riepilogo()
        self.assertAlmostEqual(riepilogo["casa"], 732.4)
        self.assertAlmostEqual(riepilogo["cibo"], 18.5)
