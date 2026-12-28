import UIKit

final class SampleCardViewController: UIViewController {
    private var tapCount = 0
    private let countLabel = UILabel()
    private let badgeView = UIView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        title = "UIKit Slice"

        badgeView.backgroundColor = .systemOrange
        badgeView.layer.cornerRadius = 24
        badgeView.layer.cornerCurve = .continuous
        badgeView.translatesAutoresizingMaskIntoConstraints = false

        let heading = UILabel()
        heading.text = "Hot-Swapped Live!"
        heading.font = .systemFont(ofSize: 28, weight: .bold)
        heading.textColor = .black
        heading.textColor = .yellow
        heading.textAlignment = .center

        let subtitle = UILabel()
        subtitle.text = "Edit this file and re-run slice.sh load\nto swap this screen without rebuilding the app."
        subtitle.font = .systemFont(ofSize: 14, weight: .regular)
        subtitle.textColor = UIColor.white.withAlphaComponent(0.85)
        subtitle.numberOfLines = 0
        subtitle.textAlignment = .justified

        countLabel.text = "Taps: 0"
        countLabel.font = .monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        countLabel.textColor = .red
        countLabel.textAlignment = .center

        var config = UIButton.Configuration.filled()
        config.title =  "Tap Me"
        config.baseBackgroundColor = .brown
        config.baseForegroundColor = .black
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 28, bottom: 12, trailing: 28)

        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.handleTap()
        })

        let stack = UIStackView(arrangedSubviews: [heading, subtitle, countLabel, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false

        badgeView.addSubview(stack)
        view.addSubview(badgeView)

        NSLayoutConstraint.activate([
            badgeView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            badgeView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            badgeView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),

            stack.topAnchor.constraint(equalTo: badgeView.topAnchor, constant: 32),
            stack.bottomAnchor.constraint(equalTo: badgeView.bottomAnchor, constant: -32),
            stack.leadingAnchor.constraint(equalTo: badgeView.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: -24)
        ])
    }

    private func handleTap() {
        tapCount += 1
        countLabel.text = "Taps: \(tapCount)"

        UIView.animate(withDuration: 0.12, animations: {
            self.badgeView.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
        }) { _ in
            UIView.animate(
                withDuration: 0.35,
                delay: 0,
                usingSpringWithDamping: 0.6,
                initialSpringVelocity: 0.8
            ) {
                self.badgeView.transform = .identity
            }
        }
    }
}
