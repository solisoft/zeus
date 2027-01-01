#pragma once

#include <QColor>
#include <QHash>
#include <QImage>
#include <QList>
#include <QSize>
#include <QString>

// What paint.zs, the Zeus program beside this file, needs for one picture, or
// the file of a place, which is only opened.
struct Order {
    int style = 0;
    int number = 1;
    QSize size;
    QList<qint32> theme;
    QString file = {};

    bool operator==(const Order &other) const {
        return style == other.style && number == other.number && size == other.size && theme == other.theme
            && file == other.file;
    }
};

struct Painted {
    QImage image;
    double milliseconds = 0;
    QString error;
};

namespace Painter {

// The styles that Zeus paints, as the command line and the file names spell
// them. The places come after the last one.
const QStringList &styles();

// The colors of a theme in the order paint.zs expects: the background, the
// text, the accent, then the others.
QList<qint32> inks(const QHash<QString, QColor> &colors);

// Any thread can call it. The first call also waits for the graphics card.
Painted paint(const Order &order);

} // namespace Painter
