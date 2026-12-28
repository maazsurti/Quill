#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SAMPLE="$SCRIPT_DIR/Example/SampleCardViewController.swift"
BACKUP="/tmp/quill-slice-demo-backup.swift"

cp "$SAMPLE" "$BACKUP"
restore() {
    if [[ -f "$BACKUP" ]]; then
        cp "$BACKUP" "$SAMPLE"
        rm -f "$BACKUP"
    fi
}
trap restore EXIT

echo "1/3 Loading Indigo card..."
"$SCRIPT_DIR/slice.sh" host >/dev/null
cat > "$SAMPLE" <<'EOF'
import UIKit

final class SampleCardViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        title = "Demo 1/3"

        let card = UIView()
        card.backgroundColor = .systemIndigo
        card.layer.cornerRadius = 24
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false

        let label = UILabel()
        label.text = "1 · Live UIKit Slice"
        label.font = .systemFont(ofSize: 28, weight: .bold)
        label.textColor = .white
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(label)
        view.addSubview(card)
        NSLayoutConstraint.activate([
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            card.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            card.heightAnchor.constraint(equalToConstant: 200),
            label.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: card.centerYAnchor)
        ])
    }
}
EOF
"$SCRIPT_DIR/slice.sh" load "$SAMPLE" --nav
sleep 1.5

echo "2/3 Hot-swapping to Teal layout..."
cat > "$SAMPLE" <<'EOF'
import UIKit

final class SampleCardViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "Demo 2/3"

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        for item in [("Build time", "~1s"), ("Host load", "<100ms"), ("App reinstalls", "0")] {
            let row = UIView()
            row.backgroundColor = .systemTeal
            row.layer.cornerRadius = 18
            row.layer.cornerCurve = .continuous

            let k = UILabel()
            k.text = item.0
            k.font = .systemFont(ofSize: 17, weight: .medium)
            k.textColor = .white

            let v = UILabel()
            v.text = item.1
            v.font = .monospacedDigitSystemFont(ofSize: 20, weight: .bold)
            v.textColor = .white

            let inner = UIStackView(arrangedSubviews: [k, v])
            inner.distribution = .equalSpacing
            inner.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(inner)
            NSLayoutConstraint.activate([
                row.heightAnchor.constraint(equalToConstant: 64),
                inner.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 20),
                inner.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -20),
                inner.centerYAnchor.constraint(equalTo: row.centerYAnchor)
            ])
            stack.addArrangedSubview(row)
        }

        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24)
        ])
    }
}
EOF
"$SCRIPT_DIR/slice.sh" load "$SAMPLE" --nav
sleep 1.5

echo "3/3 Hot-swapping back to interactive card..."
cp "$BACKUP" "$SAMPLE"
"$SCRIPT_DIR/slice.sh" load "$SAMPLE" --nav
echo "Demo complete."
