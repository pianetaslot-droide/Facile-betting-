import UIKit
import WebKit
import Speech
import AVFoundation

// v2.0 - Mobile site automation (appsport.snai.it) + DeepSeek AI
class ViewController: UIViewController, SFSpeechRecognizerDelegate, WKNavigationDelegate {

    // MARK: - UI
    var webView: WKWebView!
    let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "it-IT"))
    var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    var recognitionTask: SFSpeechRecognitionTask?
    let audioEngine = AVAudioEngine()

    var lastRecognizedText: String = ""
    var isRecording = false

    let recordButton = UIButton()
    let clearButton = UIButton()
    let statusLabel = UILabel()

    // MARK: - Config
    let mobileBaseURL = "https://appsport.snai.it/mobile/main/home"
    let deepSeekKey = "sk-c41a233eb02043d68c27b67ee087f5a8"

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        UIApplication.shared.isIdleTimerDisabled = true
        setupUI()
        requestSpeechAuthorization()
    }

    func setupUI() {
        view.backgroundColor = UIColor(red: 0.15, green: 0.18, blue: 0.22, alpha: 1)

        // Status label
        statusLabel.frame = CGRect(x: 20, y: 44, width: view.frame.width - 40, height: 30)
        statusLabel.textColor = .orange
        statusLabel.font = .boldSystemFont(ofSize: 14)
        statusLabel.textAlignment = .center
        statusLabel.text = "Pronto"
        view.addSubview(statusLabel)

        // WebView
        let webConfig = WKWebViewConfiguration()
        webView = WKWebView(frame: CGRect(x: 0, y: 74, width: view.frame.width, height: view.frame.height - 274), configuration: webConfig)
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.5 Mobile/15E148 Safari/604.1"
        webView.navigationDelegate = self
        webView.load(URLRequest(url: URL(string: mobileBaseURL)!))
        view.addSubview(webView)

        let buttonY = view.frame.height - 180
        // Record button (70%)
        recordButton.frame = CGRect(x: 20, y: buttonY, width: view.frame.width * 0.7 - 25, height: 100)
        recordButton.backgroundColor = .systemRed
        recordButton.setTitle("PREMI E PARLA", for: .normal)
        recordButton.titleLabel?.font = .boldSystemFont(ofSize: 26)
        recordButton.layer.cornerRadius = 25
        recordButton.addTarget(self, action: #selector(toggleRecording), for: .touchUpInside)
        view.addSubview(recordButton)

        // Clear button (30%)
        clearButton.frame = CGRect(x: view.frame.width * 0.7 + 5, y: buttonY, width: view.frame.width * 0.3 - 25, height: 100)
        clearButton.backgroundColor = .systemGray
        clearButton.setTitle("PULISCI", for: .normal)
        clearButton.titleLabel?.font = .boldSystemFont(ofSize: 18)
        clearButton.layer.cornerRadius = 25
        clearButton.addTarget(self, action: #selector(clearWebView), for: .touchUpInside)
        view.addSubview(clearButton)
    }

    @objc func clearWebView() {
        webView.load(URLRequest(url: URL(string: mobileBaseURL)!))
        updateStatus("Reset completato")
    }

    func updateStatus(_ text: String) {
        DispatchQueue.main.async { self.statusLabel.text = text }
    }

    // MARK: - Speech

    func requestSpeechAuthorization() {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async { self.recordButton.isEnabled = (status == .authorized) }
        }
    }

    @objc func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    func startRecording() {
        isRecording = true
        lastRecognizedText = ""
        recordButton.backgroundColor = .darkGray

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try? session.setActive(true)

        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            self.recognitionRequest?.append(buffer)
            let ch = buffer.floatChannelData?[0]
            let frames = Int(buffer.frameLength)
            var sum: Float = 0
            for i in 0..<frames { sum += ch![i] * ch![i] }
            let rms = sqrt(sum / Float(frames))
            DispatchQueue.main.async {
                if self.isRecording {
                    self.recordButton.setTitle(rms > 0.1 ? "FERMA..." : "FERMA", for: .normal)
                }
            }
        }

        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest!) { result, error in
            if let result = result { self.lastRecognizedText = result.bestTranscription.formattedString }
            if error != nil || (result?.isFinal ?? false) {
                self.audioEngine.stop()
                inputNode.removeTap(onBus: 0)
            }
        }

        audioEngine.prepare()
        try? audioEngine.start()
        updateStatus("Sto ascoltando...")
    }

    func stopRecording() {
        isRecording = false
        recordButton.backgroundColor = .systemRed
        recordButton.setTitle("PREMI E PARLA", for: .normal)
        audioEngine.stop()
        recognitionRequest?.endAudio()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            let text = self.lastRecognizedText
            guard !text.isEmpty else {
                self.updateStatus("Nessun testo riconosciuto")
                return
            }
            self.updateStatus("Riconosciuto: \(text)")
            self.analyzeWithDeepSeek(text: text)
        }
    }

    // MARK: - DeepSeek AI

    func analyzeWithDeepSeek(text: String) {
        updateStatus("AI analisi in corso...")

        let url = URL(string: "https://api.deepseek.com/chat/completions")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(deepSeekKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let systemPrompt = """
        Sei un assistente per una sala scommesse italiana (concessionario Snai).
        Analizza il testo dettato dal cliente ed estrai le scommesse sportive.
        Rispondi SOLO in JSON valido con questa struttura:
        {
          "scommesse": [
            {
              "squadra_casa": "NomeSquadra1",
              "squadra_ospite": "NomeSquadra2",
              "tipo": "1" oppure "X" oppure "2",
              "importo": null,
              "query_ricerca": "Squadra1 Squadra2"
            }
          ]
        }

        Regole:
        - tipo: "1" = vittoria casa, "X" = pareggio, "2" = vittoria ospite
        - query_ricerca: i nomi delle due squadre separati da spazio (senza "Serie A", "calcio" ecc.)
        - Se il cliente dice "pareggio" o "ics", tipo = "X"
        - Se dice "vince [squadra]", determina se e' casa(1) o ospite(2)
        - Se non specificate, le squadre sono di Serie A italiana
        - Rispondi SOLO con il JSON, nessun testo aggiuntivo
        """

        let body: [String: Any] = [
            "model": "deepseek-chat",
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": text]
            ],
            "temperature": 0.1
        ]

        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: request) { data, _, error in
            guard let data = data, error == nil else {
                self.updateStatus("Errore AI: \(error?.localizedDescription ?? "sconosciuto")")
                return
            }

            do {
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let choices = json["choices"] as? [[String: Any]],
                      let message = choices.first?["message"] as? [String: Any],
                      let content = message["content"] as? String else {
                    self.updateStatus("Errore: risposta AI non valida")
                    return
                }

                print("[DeepSeek] Response: \(content)")

                // Clean markdown wrapping if present
                var cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.hasPrefix("```json") { cleaned = String(cleaned.dropFirst(7)) }
                if cleaned.hasPrefix("```") { cleaned = String(cleaned.dropFirst(3)) }
                if cleaned.hasSuffix("```") { cleaned = String(cleaned.dropLast(3)) }
                cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

                guard let responseData = cleaned.data(using: .utf8),
                      let parsed = try JSONSerialization.jsonObject(with: responseData) as? [String: Any],
                      let scommesse = parsed["scommesse"] as? [[String: Any]] else {
                    self.updateStatus("Errore: JSON non valido")
                    return
                }

                let count = scommesse.count
                self.updateStatus("Trovate \(count) scommesse. Automazione...")
                DispatchQueue.main.async {
                    self.runAutomation(scommesse: scommesse)
                }
            } catch {
                self.updateStatus("Errore parsing: \(error.localizedDescription)")
            }
        }.resume()
    }

    // MARK: - Snai Mobile Automation

    func runAutomation(scommesse: [[String: Any]]) {
        guard !scommesse.isEmpty else {
            updateStatus("Nessuna scommessa da inserire")
            return
        }

        // Process bets sequentially
        processBet(at: 0, scommesse: scommesse)
    }

    func processBet(at index: Int, scommesse: [[String: Any]]) {
        guard index < scommesse.count else {
            // All bets added, now open carrello and click PRENOTA
            updateStatus("Tutte le quote selezionate. Apro carrello...")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self.openCarrelloAndPrenota()
            }
            return
        }

        let bet = scommesse[index]
        let query = bet["query_ricerca"] as? String ?? ""
        let tipo = bet["tipo"] as? String ?? "1"
        let total = scommesse.count

        updateStatus("Scommessa \(index + 1)/\(total): \(query)...")

        // Step 1: Navigate to search results
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let searchURL = "https://appsport.snai.it/mobile/main/ricerca?search=\(encoded)"
        webView.load(URLRequest(url: URL(string: searchURL)!))

        // Wait for page load, then click odds
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            self.clickOddsOnSearchResults(tipo: tipo, betIndex: index, scommesse: scommesse)
        }
    }

    func clickOddsOnSearchResults(tipo: String, betIndex: Int, scommesse: [[String: Any]]) {
        // Find the correct odds column (1=0, X=1, 2=2) and click it
        let js = """
        (function() {
            var labels = document.querySelectorAll('td.app-evento-label, td.app-evento-label-selected');
            var quotas = document.querySelectorAll('td.app-evento-quota');
            var tipo = '\(tipo)';

            // Find which column matches the tipo
            var targetIdx = -1;
            for (var i = 0; i < labels.length; i++) {
                if (labels[i].textContent.trim() === tipo) {
                    targetIdx = i;
                    break;
                }
            }

            // Click the corresponding quota
            if (targetIdx >= 0 && targetIdx < quotas.length) {
                quotas[targetIdx].click();
                return JSON.stringify({status: 'clicked', tipo: tipo, quota: quotas[targetIdx].textContent.trim(), idx: targetIdx});
            }

            return JSON.stringify({status: 'not_found', tipo: tipo, labels: labels.length, quotas: quotas.length});
        })()
        """

        webView.evaluateJavaScript(js) { result, error in
            if let resultStr = result as? String {
                print("[Automation] Odds click: \(resultStr)")

                if let data = resultStr.data(using: .utf8),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   json["status"] as? String == "clicked" {
                    let quota = json["quota"] as? String ?? ""
                    self.updateStatus("Quota \(tipo) (\(quota)) selezionata!")

                    // Wait for bottom bar, then process next bet
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        // Close the "SINGOLA" bottom bar by navigating back, then process next bet
                        // The odds stay selected in the carrello even after navigating away
                        self.processBet(at: betIndex + 1, scommesse: scommesse)
                    }
                } else {
                    // Retry once after more time
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        self.webView.evaluateJavaScript(js) { result2, _ in
                            if let r = result2 as? String { print("[Automation] Retry: \(r)") }
                            self.processBet(at: betIndex + 1, scommesse: scommesse)
                        }
                    }
                }
            } else if let error = error {
                print("[Automation] JS Error: \(error.localizedDescription)")
                self.updateStatus("Errore: \(error.localizedDescription)")
            }
        }
    }

    func openCarrelloAndPrenota() {
        // Click on the "SINGOLA" or carrello trigger at the bottom
        let jsOpenCarrello = """
        (function() {
            // Look for the SINGOLA/MULTIPLA bar at the bottom
            var triggers = document.querySelectorAll('[class*="CarrelloTrigger"], [class*="carrello-trigger"]');
            if (triggers.length > 0) {
                triggers[0].click();
                return JSON.stringify({status: 'trigger_clicked'});
            }

            // Try finding any bottom bar with bet info
            var allEls = document.querySelectorAll('*');
            for (var i = 0; i < allEls.length; i++) {
                var text = allEls[i].textContent.trim();
                if ((text.startsWith('SINGOLA') || text.startsWith('MULTIPLA')) && text.length < 30) {
                    allEls[i].click();
                    return JSON.stringify({status: 'bar_clicked', text: text});
                }
            }

            return JSON.stringify({status: 'no_trigger'});
        })()
        """

        webView.evaluateJavaScript(jsOpenCarrello) { result, _ in
            if let r = result as? String { print("[Automation] Open carrello: \(r)") }

            // Wait for carrello to open, then click PRENOTA
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                self.clickPrenota()
            }
        }
    }

    func clickPrenota() {
        updateStatus("Clicco PRENOTA...")

        let js = """
        (function() {
            var buttons = document.querySelectorAll('button');
            for (var i = 0; i < buttons.length; i++) {
                if (buttons[i].textContent.trim() === 'PRENOTA') {
                    buttons[i].click();
                    return JSON.stringify({status: 'prenota_clicked'});
                }
            }
            return JSON.stringify({status: 'prenota_not_found'});
        })()
        """

        webView.evaluateJavaScript(js) { result, error in
            if let r = result as? String {
                print("[Automation] PRENOTA: \(r)")

                if r.contains("prenota_clicked") {
                    // Wait for result
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                        self.readBookingResult()
                    }
                } else {
                    self.updateStatus("Bottone PRENOTA non trovato")
                }
            }
        }
    }

    func readBookingResult() {
        let js = """
        (function() {
            var result = {status: 'not_found', nickname: null};

            // Look for "COMPLIMENTI!" success message
            var allSpans = document.querySelectorAll('span');
            var foundSuccess = false;
            for (var i = 0; i < allSpans.length; i++) {
                if (allSpans[i].textContent.trim() === 'COMPLIMENTI!') {
                    foundSuccess = true;
                    break;
                }
            }

            if (foundSuccess) {
                // Find nickname: span.app-label-large-bold after "Nickname" label
                var spans = document.querySelectorAll('span.app-label-large-bold');
                for (var i = 0; i < spans.length; i++) {
                    var text = spans[i].textContent.trim();
                    if (text.length >= 4 && text.length <= 20 && /^[A-Z0-9]+$/.test(text)) {
                        result.nickname = text;
                        result.status = 'success';
                        break;
                    }
                }
            }

            return JSON.stringify(result);
        })()
        """

        // Try multiple times
        readBookingResultWithRetry(js: js, attempts: 0)
    }

    func readBookingResultWithRetry(js: String, attempts: Int) {
        guard attempts < 6 else {
            updateStatus("Codice prenotazione non trovato")
            return
        }

        webView.evaluateJavaScript(js) { result, _ in
            if let r = result as? String,
               let data = r.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               json["status"] as? String == "success",
               let nickname = json["nickname"] as? String {
                self.updateStatus("PRENOTATO! Nickname: \(nickname)")
                self.showSuccessAlert(nickname: nickname)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    self.readBookingResultWithRetry(js: js, attempts: attempts + 1)
                }
            }
        }
    }

    func showSuccessAlert(nickname: String) {
        let alert = UIAlertController(
            title: "PRENOTAZIONE RIUSCITA!",
            message: "Nickname: \(nickname)\nValido 24 ore\n\nComunica questo nickname al punto SNAI",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Invia via WhatsApp", style: .default) { _ in
            self.sendWhatsApp(nickname: nickname)
        })
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        present(alert, animated: true)
    }

    func sendWhatsApp(nickname: String) {
        // TODO: configure staff phone number
        let phone = "39XXXXXXXXXX" // Replace with actual staff number
        let message = "PRENOTAZIONE SNAI\nNickname: \(nickname)\nValido 24 ore"
        let encoded = message.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""

        if let url = URL(string: "whatsapp://send?phone=\(phone)&text=\(encoded)"),
           UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        } else if let url = URL(string: "https://wa.me/\(phone)?text=\(encoded)") {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        print("[WebView] Loaded: \(webView.url?.absoluteString ?? "")")
    }
}
