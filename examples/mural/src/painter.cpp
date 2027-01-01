#include "painter.h"

#include <QElapsedTimer>

#include "paint.h"
#include "places.h"

namespace Painter {

const QStringList &styles() {
    static const QStringList styles{"silk", "ridges", "contours", "waves", "bloom"};
    return styles;
}

QList<qint32> inks(const QHash<QString, QColor> &colors) {
    const QColor text = colors.value("foreground", QColor("#e6e6e9"));
    QList<qint32> inks;
    auto add = [&](const QString &name, const QColor &otherwise) {
        inks << qint32(colors.value(name, otherwise).rgb() & 0xffffff);
    };
    add("background", QColor("#0e0e10"));
    inks << qint32(text.rgb() & 0xffffff);
    add("accent", text);
    for (const char *name : {"red", "orange", "yellow", "green", "cyan", "blue", "magenta"})
        if (colors.contains(name))
            add(name, text);
    return inks;
}

Painted paint(const Order &order) {
    if (!order.file.isEmpty())
        return PlaceFolder::open(order.file, order.size);
    Painted done;
    done.image = QImage(order.size, QImage::Format_RGB32);
    if (done.image.isNull()) {
        done.error = "there is no memory for a picture of this size";
        return done;
    }
    // Zeus writes into the image itself: its lines follow each other without a gap.
    auto *pixels = reinterpret_cast<int32_t *>(done.image.bits());
    QElapsedTimer timer;
    timer.start();
    const int failed = paint_picture(pixels, qint64(order.size.width()) * order.size.height(), order.size.width(),
                                     order.style, order.number, order.theme.constData(), order.theme.size(), 2);
    done.milliseconds = timer.nsecsElapsed() / 1e6;
    if (failed) {
        done.image = QImage();
        done.error = QString::fromUtf8(paint_error());
    }
    return done;
}

} // namespace Painter
