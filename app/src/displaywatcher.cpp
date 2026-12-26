#include "displaywatcher.h"

#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDebug>

namespace {

const int kOffDelayMs = 15 * 1000;

} // namespace

DisplayWatcher::DisplayWatcher(QObject *parent)
    : QObject(parent)
    , m_displayOn(true)
{
    m_offDelayTimer.setSingleShot(true);
    m_offDelayTimer.setInterval(kOffDelayMs);
    connect(&m_offDelayTimer, SIGNAL(timeout()), this, SLOT(onOffDelayTimeout()));

    // Base.permission already allows system-bus talk to com.nokia.mce.
    QDBusConnection bus = QDBusConnection::systemBus();
    if (!bus.connect(QStringLiteral("com.nokia.mce"),
                     QStringLiteral("/com/nokia/mce/signal"),
                     QStringLiteral("com.nokia.mce.signal"),
                     QStringLiteral("display_status_ind"),
                     this, SLOT(onDisplayStatus(QString)))) {
        qWarning() << "Helmsman display: display_status_ind subscribe failed";
        return;
    }
    const QDBusMessage call = QDBusMessage::createMethodCall(
                QStringLiteral("com.nokia.mce"),
                QStringLiteral("/com/nokia/mce/request"),
                QStringLiteral("com.nokia.mce.request"),
                QStringLiteral("get_display_status"));
    QDBusPendingCallWatcher *watcher =
            new QDBusPendingCallWatcher(bus.asyncCall(call), this);
    connect(watcher, SIGNAL(finished(QDBusPendingCallWatcher*)),
            this, SLOT(onInitialStatus(QDBusPendingCallWatcher*)));
}

bool DisplayWatcher::displayOn() const
{
    return m_displayOn;
}

void DisplayWatcher::onInitialStatus(QDBusPendingCallWatcher *watcher)
{
    const QDBusPendingReply<QString> reply = *watcher;
    watcher->deleteLater();
    if (reply.isError())
        qWarning() << "Helmsman display: get_display_status failed" << reply.error().message();
    else
        onDisplayStatus(reply.value());
}

void DisplayWatcher::onDisplayStatus(const QString &status)
{
    // "on", "dimmed" or "off"
    if (status == QLatin1String("off")) {
        if (m_displayOn && !m_offDelayTimer.isActive())
            m_offDelayTimer.start();
        return;
    }
    m_offDelayTimer.stop();
    if (m_displayOn)
        return;
    m_displayOn = true;
    emit displayOnChanged();
}

void DisplayWatcher::onOffDelayTimeout()
{
    if (!m_displayOn)
        return;
    m_displayOn = false;
    emit displayOnChanged();
}
