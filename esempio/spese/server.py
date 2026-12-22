"""Un piccolo server web che risponde con le spese in formato JSON."""

import json
from dataclasses import asdict
from http.server import BaseHTTPRequestHandler, HTTPServer

from archivio import Archivio


class Risposte(BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        archivio = Archivio()
        if self.path == "/spese":
            self.invia(200, [asdict(spesa) for spesa in archivio.elenco()])
        elif self.path == "/riepilogo":
            self.invia(200, archivio.riepilogo())
        else:
            self.invia(404, {"errore": "pagina non trovata"})
        archivio.chiudi()

    def invia(self, stato: int, dati: object) -> None:
        testo = json.dumps(dati, ensure_ascii=False).encode()
        self.send_response(stato)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(testo)))
        self.end_headers()
        self.wfile.write(testo)


if __name__ == "__main__":
    print("Server pronto su http://localhost:8000")
    HTTPServer(("localhost", 8000), Risposte).serve_forever()
