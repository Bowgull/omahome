import UIKit
import UserNotifications
import UserNotificationsUI

// A whisper held open on the lock screen (sheet 116): wood, the class picture in a brass ring, the name in its class
// colour, the words in a chat bubble. The buttons under it are Apple's; the app makes them (OmaAlerts).
final class WhisperViewController: UIViewController, UNNotificationContentExtension {
    private let face = UIImageView(), name = UILabel(), words = UILabel(), bubble = UIView()
    private static let brass = UIColor(red: 0.784, green: 0.588, blue: 0.18, alpha: 1), edge = UIColor(red: 0.039, green: 0.024, blue: 0.016, alpha: 1)
    private static let classes: [String: UInt32] = ["WARRIOR": 0xC69B6D, "PALADIN": 0xF48CBA, "HUNTER": 0xAAD372, "ROGUE": 0xFFF468, "PRIEST": 0xFFFFFF,
                                                    "SHAMAN": 0x0070DD, "MAGE": 0x3FC7EB, "WARLOCK": 0x8788EE, "DRUID": 0xFF7C0A]
    private static func rgb(_ h: UInt32) -> UIColor { UIColor(red: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.13, green: 0.08, blue: 0.045, alpha: 1)
        let wood = UIImageView(image: UIImage(named: "wood")); wood.contentMode = .scaleAspectFill; wood.clipsToBounds = true
        wood.layer.magnificationFilter = .nearest
        let line = UIView(); line.backgroundColor = Self.brass
        face.contentMode = .scaleAspectFill; face.clipsToBounds = true; face.layer.cornerRadius = 23; face.layer.borderWidth = 2; face.layer.borderColor = Self.brass.cgColor
        name.numberOfLines = 1; name.adjustsFontSizeToFitWidth = true; name.minimumScaleFactor = 0.7
        words.font = .systemFont(ofSize: 17); words.textColor = UIColor(white: 0.957, alpha: 1); words.numberOfLines = 0
        bubble.backgroundColor = Self.rgb(0x334158); bubble.layer.cornerRadius = 11; bubble.layer.borderWidth = 2; bubble.layer.borderColor = Self.edge.cgColor
        for v in [wood, line, face, name, bubble] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        words.translatesAutoresizingMaskIntoConstraints = false; bubble.addSubview(words)
        let bottom = view.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: 20); bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            wood.topAnchor.constraint(equalTo: view.topAnchor), wood.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            wood.leadingAnchor.constraint(equalTo: view.leadingAnchor), wood.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            line.topAnchor.constraint(equalTo: view.topAnchor), line.heightAnchor.constraint(equalToConstant: 3),
            line.leadingAnchor.constraint(equalTo: view.leadingAnchor), line.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            face.topAnchor.constraint(equalTo: view.topAnchor, constant: 20), face.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            face.widthAnchor.constraint(equalToConstant: 46), face.heightAnchor.constraint(equalToConstant: 46),
            name.topAnchor.constraint(equalTo: view.topAnchor, constant: 18), name.leadingAnchor.constraint(equalTo: face.trailingAnchor, constant: 13),
            name.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -16),
            bubble.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 6), bubble.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            bubble.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -16),
            words.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 9), words.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -9),
            words.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 14), words.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -14),
            bottom,
        ])
    }

    func didReceive(_ notification: UNNotification) {
        let c = notification.request.content, who = c.userInfo["name"] as? String ?? "", cls = c.userInfo["cls"] as? String ?? ""
        let t = NSMutableAttributedString(string: who, attributes: [.font: UIFont.systemFont(ofSize: 17, weight: .bold), .foregroundColor: Self.rgb(Self.classes[cls] ?? 0xF7EAD0)])
        t.append(NSAttributedString(string: "  Whisper", attributes: [.font: UIFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: Self.rgb(0xFF80FF)]))
        name.attributedText = t
        words.text = c.userInfo["said"] as? String ?? c.body
        if let a = c.attachments.first, a.url.startAccessingSecurityScopedResource() {
            if let d = try? Data(contentsOf: a.url) { face.image = UIImage(data: d) }
            a.url.stopAccessingSecurityScopedResource()
        }
        if face.image == nil {                               // class not known: his first letter instead
            face.backgroundColor = Self.rgb(0x334158)
            let l = UILabel(frame: CGRect(x: 0, y: 0, width: 46, height: 46)); l.textAlignment = .center; l.text = who.first.map { String($0).uppercased() }
            l.font = .systemFont(ofSize: 20, weight: .bold); l.textColor = Self.rgb(0xF7EAD0); face.addSubview(l)
        }
        view.layoutIfNeeded()
        let w = view.bounds.width > 0 ? view.bounds.width : 364
        let h = view.systemLayoutSizeFitting(CGSize(width: w, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        preferredContentSize = CGSize(width: w, height: max(104, h))
    }
}
