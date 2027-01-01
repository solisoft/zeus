#include "places.h"

#include <QDir>
#include <QElapsedTimer>
#include <QImageReader>
#include <QStandardPaths>

namespace PlaceFolder {

QString standard() {
    return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + "/mural/places";
}

QList<Place> read(const QString &folder) {
    static const QStringList times{"dawn", "day", "evening", "night"};
    QList<Place> places;
    if (folder.isEmpty())
        return places;
    for (const QFileInfo &file : QDir(folder).entryInfoList({"*.jpg", "*.jpeg", "*.png", "*.webp"}, QDir::Files, QDir::Name)) {
        Place place{file.absoluteFilePath(), file.completeBaseName(), {}, {}};
        QStringList words = place.id.split('-', Qt::SkipEmptyParts);
        if (words.size() > 1 && times.contains(words.last()))
            place.time = words.takeLast();
        for (QString &word : words)
            word[0] = word[0].toUpper();
        place.name = words.join(' ');
        places << place;
    }
    return places;
}

int first(const QList<Place> &places, const QString &theme, bool light) {
    int best = 0, most = -1;
    for (int i = 0; i < places.size(); ++i) {
        const bool named = !theme.isEmpty() && places[i].id.startsWith(theme);
        // Evening rather than night or dawn: the lamps are on and it isn't black.
        const bool fits = places[i].time == (light ? "day" : "evening");
        if (const int points = 2 * named + fits; points > most) {
            most = points;
            best = i;
        }
    }
    return best;
}

Painted open(const QString &file, QSize size) {
    Painted done;
    QElapsedTimer timer;
    timer.start();
    QImageReader reader(file);
    const QSize whole = reader.size();
    if (whole.isValid()) {
        // A JPEG is read at the smaller size at once, which is much faster.
        const QSize scaled = whole.scaled(size, Qt::KeepAspectRatioByExpanding);
        reader.setScaledSize(scaled);
        reader.setScaledClipRect(QRect(QPoint((scaled.width() - size.width()) / 2, (scaled.height() - size.height()) / 2), size));
    }
    done.image = reader.read();
    done.milliseconds = timer.nsecsElapsed() / 1e6;
    if (done.image.isNull())
        done.error = file + ": " + reader.errorString();
    return done;
}

} // namespace PlaceFolder
