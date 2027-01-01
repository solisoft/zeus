#pragma once

#include <QList>
#include <QSize>
#include <QString>

#include "painter.h"

// Pictures of places that the user keeps in a folder, beside the styles that
// Zeus paints. Mural comes with none.
struct Place {
    QString file;
    // What the file is called, as in hong-kong-evening.
    QString id;
    // What the window calls it, and the time of day at the end of the file's
    // name: dawn, day, evening or night, or nothing.
    QString name;
    QString time;
};

namespace PlaceFolder {

// ~/.local/share/mural/places
QString standard();

QList<Place> read(const QString &folder);

// Where to start: the place the theme is named after when there is one, in
// daylight for a light theme and after dark for a dark one.
int first(const QList<Place> &places, const QString &theme, bool light);

// The picture at this size, cut at the sides or at the top where its shape
// isn't that of the screen.
Painted open(const QString &file, QSize size);

} // namespace PlaceFolder
