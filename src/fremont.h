/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Fremont one-port guard. State is serialized by adap->lock, apart from
 * the ticket snapshot and end-of-delivery flag in the blocking notifier.
 * Only an unconfigured self-poll may be ended early with ERROR. A NACK
 * always comes from the EC. Never resend an accepted CEC command here.
 */
#define FMT_INTERVAL_MS 10000
#define FMT_BACKOFF_MS 60000
#define FMT_START_MS 350
#define FMT_GAP_MS 60
#define FMT_BUSY_WINDOW_MS 5000
#define FMT_QUIET_MS 100
#define FMT_SLOW_AFTER 2
#define FMT_POLL_MS 520
#define FMT_CHECK_MS 50

enum fmt_link {
	FMT_UNTESTED, FMT_FAULT, FMT_HEARD, FMT_ACK, FMT_AUDIO,
};

struct fremont_guard {
	struct delayed_work work;
	unsigned int ticket;
	unsigned int timeouts;
	unsigned int sequence;
	struct device *event_dev;
	unsigned int failures, core_timeout_ms;
	enum fmt_link link;
	u64 due, quiet_until, retry_after, busy_until, poll_due;
	u64 hold_until, disabled_at;
	unsigned int strikes, consecutive;
	bool active, stopped, asleep, pending, requested, delivering, broken;
	bool cooldown, claim_fault, timeout_fault;
	bool pre_suspend, stats_cleared;
};

static int cros_ec_cec_ec_enable(struct cec_adapter *adap, bool enable);
static int cros_ec_cec_set_log_addr(struct cec_adapter *adap, u8 logical_addr);
static void fmt_recover(struct fremont_guard *g, struct cec_adapter *a,
			bool submitting);

static inline u64 fmt_now(void)
{
	return ktime_to_ms(ktime_get());
}

/* Updates and sysfs snapshots share the adapter mutex. Only state changes
 * wake userspace. Do not export frame contents or input events.
 */
static void fmt_link_change(struct fremont_guard *g, enum fmt_link state)
{
	if (state == FMT_FAULT)
		g->failures++;
	else if (g->link == state)
		return;
	g->link = state;
	if (g->event_dev)
		sysfs_notify(&g->event_dev->kobj, NULL, "fremont_link");
}

/* A peer can start talking again while cecd has no address. A real frame
 * permits one new attempt after settling. A broadcast is not proof that
 * the adapter is able to transmit or that the audio system is responding.
 */
static void fmt_observe(struct fremont_guard *g, struct cec_adapter *a,
			const u8 *msg, unsigned int len)
{
	unsigned int from, to;
	u64 until;

	if (!g->active || g->stopped || g->asleep || g->broken ||
	    !a->is_enabled || a->phys_addr == 0xffff || len < 2)
		return;
	from = msg[0] >> 4;
	to = msg[0] & 15;
	if ((from != 0 && from != 5) ||
	    (to != 15 && !(a->log_addrs.log_addr_mask & (1U << to))))
		return;
	if (g->link == FMT_FAULT) {
		until = fmt_now() + 1800;
		if (g->hold_until > until) {
			g->hold_until = until;
			g->retry_after = until;
		}
		fmt_link_change(g, FMT_HEARD);
	} else if (g->link == FMT_ACK && from == 5 && to != 15 &&
		   len == 3 && msg[1] == CEC_MSG_REPORT_AUDIO_STATUS &&
		   (msg[2] & 127) <= 100) {
		fmt_link_change(g, FMT_AUDIO);
	}
}

/* Keep the core's full budget for keys, power actions, long frames and
 * other commands. Bound only polling and short discovery/status traffic.
 * This value is read by the CEC thread after adap_transmit returns.
 */
static void fmt_budget(struct fremont_guard *g, struct cec_adapter *a,
		       const struct cec_msg *m)
{
	unsigned int limit;

	if (!g->active)
		return;
	if (!g->core_timeout_ms)
		g->core_timeout_ms = a->xfer_timeout_ms;
	limit = g->core_timeout_ms;
	if (m->len == 1 && limit > 1150)
		limit = 1150;
	if (m->len == 2 && limit > 950 &&
	    (m->msg[1] == CEC_MSG_GIVE_AUDIO_STATUS ||
	     m->msg[1] == CEC_MSG_GIVE_SYSTEM_AUDIO_MODE_STATUS ||
	     m->msg[1] == CEC_MSG_GIVE_DEVICE_POWER_STATUS ||
	     m->msg[1] == CEC_MSG_REQUEST_ACTIVE_SOURCE))
		limit = 950;
	a->xfer_timeout_ms = limit;
}

static void fmt_schedule(struct fremont_guard *g, unsigned int ms)
{
	if (!g->stopped && !g->asleep)
		mod_delayed_work(system_percpu_wq, &g->work, msecs_to_jiffies(ms));
}

static void fmt_cancel(struct fremont_guard *g)
{
	WRITE_ONCE(g->ticket, g->ticket + 1);
	g->pending = false;
	g->requested = false;
	g->cooldown = false;
	g->claim_fault = false;
	g->timeout_fault = false;
	g->poll_due = 0;
	g->pre_suspend = false;
	g->stats_cleared = false;
	g->strikes = 0;
	cancel_delayed_work(&g->work);
}

/* The core clears tx_timeout_cnt immediately before calling adap_status().
 * Preserve an active transfer's baseline. If the core has already dropped
 * the message, record only the fact that its statistic was consumed. A
 * debugfs read must never cause a reset on its own.
 */
static void fmt_status_read(struct fremont_guard *g, struct cec_adapter *a)
{
	if (!g->active || !g->pending)
		return;
	if (a->transmit_in_progress && a->transmitting)
		g->timeouts = a->tx_timeout_cnt;
	else if (!a->transmit_in_progress && !a->transmitting &&
		 !a->transmit_in_progress_aborted && a->is_configured &&
		 !a->must_reconfigure && a->phys_addr != 0xffff &&
		 fmt_now() + FMT_CHECK_MS >= g->due)
		g->stats_cleared = true;
}

static void fmt_async_cancel(struct fremont_guard *g, const struct cec_msg *m)
{
	if (g->active && g->pending && m->sequence == g->sequence &&
	    (m->tx_status & CEC_TX_STATUS_TIMEOUT))
		g->timeout_fault = true;
}

static bool fmt_timed_out(struct fremont_guard *g, struct cec_adapter *a)
{
	return g->pending && (a->tx_timeout_cnt == g->timeouts + 1 ||
			      g->timeout_fault || g->stats_cleared);
}

static int fmt_before(struct fremont_guard *g, struct cec_adapter *a)
{
	u64 now;

	if (!g->active)
		return 0;
	if (g->stopped || g->asleep || g->broken || !a->is_enabled ||
	    a->devnode.unregistered)
		return -EIO;
	if (a->transmit_in_progress)
		return -EBUSY;

	/* The completion wakes the TX thread just before returning. Allow
	 * that thread to drop its lockless flag. Never wait for a lock holder.
	 */
	if (READ_ONCE(g->delivering)) {
		usleep_range(1000, 2000);
		if (READ_ONCE(g->delivering))
			return -EBUSY;
	}
	/* The core assigned the NEW message, but hasn't submitted it yet.
	 * Returning -EBUSY cancels that message (including key releases).
	 * Do the same recovery as the worker before issuing the first write.
	 */
	if (g->requested || fmt_timed_out(g, a) ||
	    (g->cooldown && fmt_now() >= g->retry_after))
		fmt_recover(g, a, true);
	if (g->broken || a->devnode.unregistered)
		return -EIO;

	/* Disabling and enabling the adapter is part of normal userspace
	 * address retry. Keep this limit across those rapid toggles. Once
	 * the EC has been released, do not feed it the next stuck frame.
	 * Never queue a key for later or infer the result of a poll.
	 */
	if (fmt_now() < g->hold_until) {
		if (a->is_configuring && !a->is_configured)
			msleep(65);
		return -EAGAIN;
	}
	/* The core serializes calls to adap_transmit. A prior cancelled
	 * transfer can still have an event in the notification chain. */
	if (g->pending) {
		fmt_cancel(g);
		g->quiet_until = fmt_now() + FMT_QUIET_MS;
	}
	/* Let the port settle before the next write. The CEC core starts its
	 * transfer timeout after this callback. A notifier arriving meanwhile
	 * snapshots the old ticket and cannot complete this new message.
	 */
	now = fmt_now();
	if (now < g->quiet_until)
		msleep(g->quiet_until - now);
	WRITE_ONCE(g->ticket, g->ticket + 1);
	return 0;
}

static void fmt_after(struct fremont_guard *g, struct cec_adapter *a, int rc)
{
	u64 now = fmt_now();

	if (!g->active)
		return;
	if (rc == -EBUSY) {
		if (now >= g->busy_until)
			g->strikes = 0;
		g->busy_until = now + FMT_BUSY_WINDOW_MS;
		if (++g->strikes >= 2) {
			g->requested = true;
			fmt_schedule(g, 0);
		}
		return;
	}
	g->strikes = 0;
	if (rc < 0)
		return;
	g->cooldown = false;
	g->claim_fault = false;
	g->timeout_fault = false;
	g->poll_due = 0;
	g->pending = true;
	g->pre_suspend = false;
	g->stats_cleared = false;
	g->sequence = a->transmitting->msg.sequence;
	g->timeouts = a->tx_timeout_cnt;
	g->due = now + a->xfer_timeout_ms + FMT_CHECK_MS;
	fmt_schedule(g, a->xfer_timeout_ms + FMT_CHECK_MS);
}

static bool fmt_claiming(struct cec_adapter *a, const struct cec_msg *m)
{
	return a->is_configuring && !a->is_configured && !a->must_reconfigure &&
		!a->log_addrs.log_addr_mask && a->phys_addr != 0xffff &&
		m->len == 1 && m->msg[0] != 0xff &&
		(m->msg[0] >> 4) == (m->msg[0] & 15);
}

static void fmt_arm_claim(struct fremont_guard *g, struct cec_adapter *a)
{
	if (!g->active || !g->pending || a->xfer_timeout_ms < FMT_POLL_MS + 500 ||
	    fmt_now() < g->retry_after)
		return;
	g->poll_due = fmt_now() + FMT_POLL_MS;
	fmt_schedule(g, FMT_POLL_MS);
}

/* cec_config_log_addr() abandons configuration on TIMEOUT or ABORTED.
 * Give it its normal second poll after a transport ERROR. The watchdog
 * must not choose a logical address, nor report an invented NACK.
 */
static bool fmt_claim_expired(struct fremont_guard *g, struct cec_adapter *a)
{
	u64 now = fmt_now();

	if (!g->poll_due || !g->active || !g->pending || g->stopped ||
	    g->asleep || g->broken || a->devnode.unregistered || !a->is_enabled ||
	    !a->transmitting || !a->transmit_in_progress ||
	    a->transmitting->msg.sequence != g->sequence ||
	    a->transmit_in_progress_aborted || READ_ONCE(g->delivering) ||
	    !fmt_claiming(a, &a->transmitting->msg) || now + 350 >= g->due)
		return false;
	if (now < g->poll_due)
		return false;
	fmt_cancel(g);
	g->requested = true;
	g->claim_fault = true;
	WRITE_ONCE(g->delivering, true);
	fmt_schedule(g, 10);
	return true;
}

/* Called in the blocking notifier, never with adap->lock held. Gate a
 * competing submit while the core takes the lock for the completion.
 * EC v1 has no transaction ID. A previously unseen hardware event arriving
 * after the quiet period cannot always be attributed to the correct TX.
 */
static void fmt_notify(struct fremont_guard *g, struct cec_adapter *a,
		       unsigned int ticket, u8 status, bool queued_in_sleep)
{
	if (!g->active) {
		cec_transmit_attempt_done(a, status);
		return;
	}
	mutex_lock(&a->lock);
	/* A result drained from the suspend backlog may only finish a TX
	 * which was already pending at suspend. RX is handled independently.
	 */
	if (g->stopped || ticket != g->ticket || !g->pending ||
	    (queued_in_sleep && !g->pre_suspend) ||
	    !a->is_enabled || !a->transmit_in_progress ||
	    a->transmit_in_progress_aborted || !a->transmitting ||
	    a->transmitting->msg.sequence != g->sequence) {
		mutex_unlock(&a->lock);
		return;
	}
	g->pending = false;
	g->poll_due = 0;
	g->pre_suspend = false;
	g->stats_cleared = false;
	WRITE_ONCE(g->delivering, true);
	g->consecutive = 0;
	g->retry_after = 0;
	g->hold_until = 0;
	if (status == CEC_TX_STATUS_OK && a->transmitting->msg.len > 1 &&
	    ((a->transmitting->msg.msg[0] & 15) == 0 ||
	     (a->transmitting->msg.msg[0] & 15) == 5) && g->link != FMT_AUDIO)
		fmt_link_change(g, FMT_ACK);
	g->quiet_until = fmt_now() + FMT_GAP_MS;
	cancel_delayed_work(&g->work);
	mutex_unlock(&a->lock);
	cec_transmit_attempt_done(a, status);
	WRITE_ONCE(g->delivering, false);
}

static void fmt_recover(struct fremont_guard *g, struct cec_adapter *a,
			bool submitting)
{
	u64 now = fmt_now();
	u16 mask;
	bool timeout, claim;
	int off, on, la = 0;

	if (!g->active || g->stopped || g->asleep || g->broken ||
	    !a->is_enabled || a->devnode.unregistered ||
	    (!g->pending && !g->requested && !g->cooldown))
		return;
	if (READ_ONCE(g->delivering)) {
		fmt_schedule(g, 10);
		return;
	}
	if (g->pending && now < g->due && !fmt_timed_out(g, a)) {
		fmt_schedule(g, (g->poll_due > now ? g->poll_due : g->due) - now);
		return;
	}
	if (a->transmit_in_progress || (a->transmitting && !submitting)) {
		if ((g->pending && now < g->due + 1000) || g->requested || g->cooldown)
			fmt_schedule(g, 50);
		return;
	}
	timeout = fmt_timed_out(g, a) || g->timeout_fault;
	claim = g->claim_fault;
	if (!timeout && !g->requested && !g->cooldown) {
		fmt_cancel(g);
		return;
	}

	/* Never reset in a loop, even if every client keeps retrying. */
	fmt_cancel(g);
	if (now < g->retry_after) {
		/* Don't forget a second fault merely because the reset rate
		 * limiter is still active. An accepted write supersedes this.
		 */
		g->cooldown = true;
		g->timeout_fault = timeout;
		g->claim_fault = claim;
		fmt_schedule(g, g->retry_after - now);
		return;
	}
	mask = a->log_addrs.log_addr_mask & 0x7fff;
	if (mask && (mask & (mask - 1)))
		return;
	if (g->consecutive < FMT_SLOW_AFTER)
		g->consecutive++;
	/* One wedged frame is enough. Don't pass the next queued startup
	 * message to an EC that just entered its error/retry loop.
	 */
	g->hold_until = now + (g->consecutive < FMT_SLOW_AFTER ?
				FMT_INTERVAL_MS : FMT_BACKOFF_MS);
	g->retry_after = g->hold_until;
	/* Serialize like cec_adap_enable(). Only this port is cycled.
	 * Do not re-enter the CEC core or change PA / wake configuration. */
	mutex_lock(&a->devnode.lock);
	if (a->devnode.unregistered) {
		mutex_unlock(&a->devnode.lock);
		return;
	}
	off = cros_ec_cec_ec_enable(a, false);
	if (off)
		off = cros_ec_cec_ec_enable(a, false);
	if (!off)
		usleep_range(18000, 22000);
	/* Even a failed command can have reached the EC. Restore desired state. */
	on = cros_ec_cec_ec_enable(a, true);
	if (on)
		on = cros_ec_cec_ec_enable(a, true);
	if (!on && mask) {
		la = cros_ec_cec_set_log_addr(a, __ffs(mask));
		if (la)
			la = cros_ec_cec_set_log_addr(a, __ffs(mask));
	}
	mutex_unlock(&a->devnode.lock);
	g->broken = on || la;
	fmt_link_change(g, FMT_FAULT);
	g->quiet_until = fmt_now() + FMT_QUIET_MS;
	pr_warn("fremont-cec: recovery cause=%s off=%d on=%d restore=%d mask=%04x\n",
		timeout ? "timeout" : (claim ? "claim" : "busy"), off, on, la, mask);
	if (off && !g->broken && g->consecutive < FMT_SLOW_AFTER) {
		g->cooldown = true;
		fmt_schedule(g, FMT_INTERVAL_MS);
	}
	if (g->broken)
		pr_err("fremont-cec: restore failed, TX paused until CEC re-enable or reboot\n");
}

static void fmt_recover_locked(struct fremont_guard *g, struct cec_adapter *a)
{
	if (fmt_claim_expired(g, a)) {
		mutex_unlock(&a->lock);
		cec_transmit_attempt_done(a, CEC_TX_STATUS_ERROR |
					    CEC_TX_STATUS_MAX_RETRIES);
		WRITE_ONCE(g->delivering, false);
		mutex_lock(&a->lock);
		return;
	}
	fmt_recover(g, a, false);
}

static void fmt_pause(struct fremont_guard *g, struct cec_adapter *a, bool stop)
{
	if (!g->active)
		return;
	mutex_lock(&a->lock);
	g->asleep = true;
	g->pre_suspend = g->pending;
	if (stop) {
		g->stopped = true;
		fmt_cancel(g);
	}
	mutex_unlock(&a->lock);
	cancel_delayed_work_sync(&g->work);
}

/* A fresh session can try immediately. Preserve the cooldown across
 * cecd's rapid disable/enable cycles, which take about 2 ms here. */
static void fmt_new_session(struct fremont_guard *g)
{
	if (g->link == FMT_ACK || g->link == FMT_AUDIO)
		fmt_link_change(g, FMT_UNTESTED);
	g->hold_until = 0;
	g->retry_after = 0;
	g->consecutive = 0;
	g->quiet_until = fmt_now() + FMT_START_MS;
}

static void fmt_resume(struct fremont_guard *g, struct cec_adapter *a)
{
	if (!g->active)
		return;
	mutex_lock(&a->lock);
	g->asleep = false;
	if (!g->pending && !g->requested && !g->cooldown)
		fmt_new_session(g);
	if (g->pending || g->requested || g->cooldown)
		fmt_schedule(g, 150);
	mutex_unlock(&a->lock);
}
