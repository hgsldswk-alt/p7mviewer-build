import Foundation

enum Samples {
    static func files() -> [OpenedFile] {
        let today = Date()
        let cal = Calendar(identifier: .gregorian)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        func day(_ delta: Int) -> String {
            formatter.string(from: cal.date(byAdding: .day, value: delta, to: today) ?? today)
        }
        let rows = [
            ("Officina Verde S.r.l.", "IT00000000001", "FV-1042", "Carta riciclata", 840, 22, 2),
            ("Studio Lario", "IT00000000002", "A-317", "Consulenza", 600, 22, 12),
            ("Caffè Fiore", "IT00000000003", "CF-58", "Caffè", 150, 10, -2),
            ("Officina Verde S.r.l.", "IT00000000001", "FV-1037", "Buste", 200, 22, -4)
        ]
        return rows.enumerated().compactMap { index, row -> OpenedFile? in
            let (seller, vatID, number, line, amount, rate, due) = row
            let vat = Decimal(amount * rate) / 100
            let xml = """
            <FatturaElettronica>
              <FatturaElettronicaHeader>
                <CedentePrestatore><DatiAnagrafici><IdFiscaleIVA><IdCodice>\(vatID)</IdCodice></IdFiscaleIVA>
                  <Anagrafica><Denominazione>\(seller)</Denominazione></Anagrafica>
                </DatiAnagrafici></CedentePrestatore>
                <CessionarioCommittente><DatiAnagrafici><Anagrafica><Denominazione>Casa Milano</Denominazione></Anagrafica></DatiAnagrafici></CessionarioCommittente>
              </FatturaElettronicaHeader>
              <FatturaElettronicaBody>
                <DatiGenerali><DatiGeneraliDocumento><Divisa>EUR</Divisa><Data>\(day(0))</Data><Numero>\(number)</Numero>
                  <ImportoTotaleDocumento>\(Decimal(amount) + vat)</ImportoTotaleDocumento></DatiGeneraliDocumento></DatiGenerali>
                <DatiBeniServizi><DettaglioLinee><Descrizione>\(line)</Descrizione><Quantita>2</Quantita>
                  <PrezzoTotale>\(amount)</PrezzoTotale><AliquotaIVA>\(rate)</AliquotaIVA></DettaglioLinee>
                  <DatiRiepilogo><AliquotaIVA>\(rate)</AliquotaIVA><ImponibileImporto>\(amount)</ImponibileImporto><Imposta>\(vat)</Imposta></DatiRiepilogo>
                </DatiBeniServizi>
                <DatiPagamento><DettaglioPagamento><ModalitaPagamento>MP05</ModalitaPagamento>
                  <DataScadenzaPagamento>\(day(due))</DataScadenzaPagamento><IBAN>IT00X0000000000000000000000</IBAN></DettaglioPagamento></DatiPagamento>
              </FatturaElettronicaBody>
            </FatturaElettronica>
            """
            guard var file = DocumentReader.decode(InputFile(name: number + ".xml", data: Data(xml.utf8))).first else { return nil }
            file.sample = true
            file.paid = index == 3
            if index == 0 {
                file.signature = SignatureInfo(status: .valid, signer: "Giulia Verdi", issuer: "Demo CA",
                    validFrom: cal.date(byAdding: .year, value: -1, to: today),
                    validUntil: cal.date(byAdding: .year, value: 1, to: today), signedAt: today)
            }
            return file
        }
    }
}
