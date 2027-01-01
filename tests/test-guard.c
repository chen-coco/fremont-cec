/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Single-thread state tests of the real guard header with mock EC and CEC core.
 * Build with cc -std=gnu11 -I src tests/test-guard.c -o test-guard
 */
typedef unsigned long long u64;
typedef unsigned short u16;
typedef unsigned char u8;
typedef _Bool bool;
#define true 1
#define false 0
#define EBUSY 16
#define EAGAIN 11
#define EIO 5
#define CEC_TX_STATUS_OK          0x01
#define CEC_TX_STATUS_NACK        0x04
#define CEC_TX_STATUS_ERROR       0x10
#define CEC_TX_STATUS_MAX_RETRIES 0x20
#define CEC_TX_STATUS_TIMEOUT     0x80
#define CEC_MSG_REPORT_AUDIO_STATUS 0x7a
#define CEC_MSG_GIVE_AUDIO_STATUS 0x71
#define CEC_MSG_GIVE_SYSTEM_AUDIO_MODE_STATUS 0x7d
#define CEC_MSG_GIVE_DEVICE_POWER_STATUS 0x8f
#define CEC_MSG_REQUEST_ACTIVE_SOURCE 0x85
#define NULL ((void *)0)
struct device { int kobj; };
static struct device port;
static unsigned notifications;
#define sysfs_notify(p,dir,n) ((void)(p), ++notifications)
extern int printf(const char *, ...);
extern void exit(int);
#define REQUIRE(cond) do { if (!(cond)) { printf("FAIL line %d: %s\n", __LINE__, #cond); exit(1); } } while (0)
struct delayed_work { unsigned ms; };
struct cec_msg { unsigned sequence, len, tx_status; u8 msg[16]; };
struct fake_data { struct cec_msg msg; };
struct cec_adapter {
	int lock;
	struct { int lock; bool unregistered; } devnode;
	struct { unsigned log_addr_mask; } log_addrs;
	bool is_configured, is_configuring, must_reconfigure, is_enabled;
	bool transmit_in_progress, transmit_in_progress_aborted;
	struct fake_data *transmitting;
	unsigned tx_timeout_cnt, phys_addr, xfer_timeout_ms;
};
static u64 now;
static unsigned off, on, set_la, delivered, last_status, last_la;
static int fail_enable;
#define WRITE_ONCE(p, v) ((p) = (v))
#define READ_ONCE(p) (p)
static void msleep(unsigned n) { now += n; }
#define usleep_range(x,y) msleep((x)/1000)
#define ktime_to_ms(t) (t)
#define ktime_get() now
#define msecs_to_jiffies(t) (t)
#define mod_delayed_work(q,w,t) ((w)->ms = (t))
#define cancel_delayed_work(w) ((w)->ms = 0)
#define cancel_delayed_work_sync(w) cancel_delayed_work(w)
#define mutex_lock(p) do { REQUIRE(!*(p)); *(p)=1; } while (0)
#define mutex_unlock(p) do { REQUIRE(*(p)); *(p)=0; } while (0)
#define __ffs(x) __builtin_ctz(x)
#define pr_err(...) ((void)0)
#define pr_warn(...) ((void)0)
static void cec_transmit_attempt_done(struct cec_adapter *a, u8 status)
{
	REQUIRE(!a->lock && a->transmit_in_progress);
	a->transmit_in_progress=false;
	a->transmitting=0;
	last_status=status;
	delivered++;
}
#include "fremont.h"
static int cros_ec_cec_ec_enable(struct cec_adapter *a, bool enable)
{
	REQUIRE(a->lock && a->devnode.lock);
	if (enable) on++; else off++;
	return enable && fail_enable ? -EIO : 0;
}
static int cros_ec_cec_set_log_addr(struct cec_adapter *a, u8 la)
{
	REQUIRE(a->lock && a->devnode.lock);
	last_la=la;
	set_la++;
	return 0;
}
static struct fremont_guard g;
static struct cec_adapter a;
static struct fake_data tx;
static unsigned seq;
static void fresh(int claim)
{
	a=(struct cec_adapter){.is_enabled=true, .lock=1, .phys_addr=0x1000,
		.is_configuring=claim, .is_configured=!claim, .xfer_timeout_ms=2100};
	if (!claim) a.log_addrs.log_addr_mask=1u << 8;
	g=(struct fremont_guard){.active=true, .event_dev=&port};
	notifications=0;
	off=on=delivered=last_status=set_la=fail_enable=0;
	now=1234;
	fmt_new_session(&g);
}
static int submit(int rc)
{
	tx.msg=(struct cec_msg){.sequence=++seq, .len=a.is_configuring?1:2};
	tx.msg.msg[0]=a.is_configuring?0x44:0x80;
	a.transmitting=&tx;
	int ret=fmt_before(&g,&a);
	if (ret) { a.transmitting=0; return ret; }
	if (!rc) fmt_budget(&g,&a,&tx.msg);
	fmt_after(&g,&a,rc);
	if (!rc && fmt_claiming(&a,&tx.msg)) fmt_arm_claim(&g,&a);
	if (!rc) a.transmit_in_progress=true; else a.transmitting=0;
	return rc;
}
static void expire_poll(void)
{
	REQUIRE(g.pending && g.poll_due);
	now=g.poll_due-1;
	fmt_recover_locked(&g,&a);
	REQUIRE(a.transmit_in_progress);
	now++;
	fmt_recover_locked(&g,&a);
	REQUIRE(!g.pending && !a.transmit_in_progress);
	REQUIRE(last_status==(CEC_TX_STATUS_ERROR|CEC_TX_STATUS_MAX_RETRIES));
	now+=10;
	fmt_recover_locked(&g,&a);
}
static void result(unsigned ticket, u8 status, bool sleep)
{
	mutex_unlock(&a.lock);
	fmt_notify(&g,&a,ticket,status,sleep);
	mutex_lock(&a.lock);
}
static void timeout(void)
{
	now=g.due;
	a.transmit_in_progress=false;
	a.transmitting=0;
	a.tx_timeout_cnt++;
	fmt_recover_locked(&g,&a);
}
int main(void)
{
	fresh(1);
	REQUIRE(!submit(0) && now==1234+FMT_START_MS);
	result(g.ticket-1,CEC_TX_STATUS_OK,false);
	REQUIRE(!delivered && g.pending);
	result(g.ticket,CEC_TX_STATUS_OK,true);
	REQUIRE(!delivered && g.pending);
	result(g.ticket,CEC_TX_STATUS_NACK|CEC_TX_STATUS_MAX_RETRIES,false);
	REQUIRE(delivered==1 && !off && !g.pending && (last_status&CEC_TX_STATUS_NACK));
	printf("PASS valid NACK, stale ticket, suspend backlog\n");
	fresh(1);
	REQUIRE(!submit(0)); expire_poll();
	REQUIRE(off==1 && on==1 && !set_la && g.consecutive==1);
	REQUIRE(g.link==FMT_FAULT && g.failures==1 && notifications==1);
	REQUIRE(g.hold_until>now && delivered==1 && submit(0)==-EAGAIN);
	for (int i=0; i<20; i++) {
		fmt_cancel(&g);
		REQUIRE(submit(0)==-EAGAIN);
		REQUIRE(!a.transmit_in_progress && !g.pending);
	}
	REQUIRE(off==1 && delivered==1);
	now=g.hold_until;
	REQUIRE(!submit(0)); expire_poll();
	REQUIRE(off==2 && on==2 && g.hold_until>=now+59000);
	REQUIRE(submit(0)==-EAGAIN);
	now=g.hold_until;
	REQUIRE(!submit(0));
	result(g.ticket,CEC_TX_STATUS_OK,false);
	REQUIRE(!g.hold_until && !g.consecutive && delivered==3);
	REQUIRE(g.link==FMT_FAULT && g.failures==2);
	printf("PASS 20 reconfigurations, limited real attempts, recovery and expiry\n");
	fresh(0);
	REQUIRE(!submit(0)); timeout();
	REQUIRE(off==1 && on==1 && set_la==1 && last_la==8 && !delivered);
	REQUIRE(submit(0)==-EAGAIN);
	now=g.hold_until;
	REQUIRE(!submit(0)); timeout();
	REQUIRE(off==2 && on==2 && set_la==2 && !delivered && submit(0)==-EAGAIN);
	fmt_new_session(&g);
	REQUIRE(!submit(0));
	result(g.ticket,CEC_TX_STATUS_OK,false);
	REQUIRE(delivered==1 && last_status==CEC_TX_STATUS_OK && g.link==FMT_ACK);
	printf("PASS restore address 8 without replay or fake TX completion\n");
	fresh(0);
	REQUIRE(!submit(0));
	tx.msg.tx_status=CEC_TX_STATUS_TIMEOUT;
	fmt_async_cancel(&g,&tx.msg);
	REQUIRE(g.timeout_fault);
	a.transmit_in_progress=false;
	a.transmitting=0;
	fmt_recover_locked(&g,&a);
	REQUIRE(off==1 && on==1 && !delivered && last_la==8);
	printf("PASS nonblocking cancellation without replay\n");
	fresh(0);
	REQUIRE(submit(-EBUSY)==-EBUSY && !g.requested);
	REQUIRE(submit(-EBUSY)==-EBUSY && g.requested);
	fmt_recover_locked(&g,&a);
	REQUIRE(off==1 && on==1 && !delivered);
	now=g.hold_until;
	REQUIRE(!submit(0));
	fail_enable=1; timeout();
	REQUIRE(g.broken && submit(0)==-EIO && !delivered);
	printf("PASS refused writes and failed hardware restore\n");
	fresh(0);
	REQUIRE(!submit(0));
	fmt_status_read(&g,&a);
	REQUIRE(!off);
	mutex_unlock(&a.lock);
	fmt_pause(&g,&a,false);
	REQUIRE(g.asleep && g.pre_suspend);
	fmt_resume(&g,&a);
	mutex_lock(&a.lock);
	result(g.ticket,CEC_TX_STATUS_OK,true);
	REQUIRE(delivered==1 && !g.pending);
	mutex_unlock(&a.lock);
	fmt_pause(&g,&a,true);
	mutex_lock(&a.lock);
	REQUIRE(submit(0)==-EIO);
	printf("PASS status, suspend, resume, detach\n");
	fresh(0);
	struct cec_msg query={.len=2, .msg={0x85,0x71}};
	fmt_budget(&g,&a,&query);
	REQUIRE(a.xfer_timeout_ms==950 && g.core_timeout_ms==2100);
	query.msg[1]=0x45;
	fmt_budget(&g,&a,&query);
	REQUIRE(a.xfer_timeout_ms==2100);
	query.len=1;
	fmt_budget(&g,&a,&query);
	REQUIRE(a.xfer_timeout_ms==1150);
	query.len=16;
	fmt_budget(&g,&a,&query);
	REQUIRE(a.xfer_timeout_ms==2100);
	printf("PASS polling and discovery deadlines, full budget for key release and long messages\n");
	fresh(0);
	REQUIRE(!submit(0)); timeout();
	u64 hold=g.hold_until;
	fmt_observe(&g,&a,(u8[]){0x54,0x7a,41},3);
	fmt_observe(&g,&a,(u8[]){0x08},1);
	fmt_observe(&g,&a,(u8[]){0x2f,0x85},2);
	REQUIRE(g.link==FMT_FAULT && hold==g.hold_until && notifications==1);
	fmt_observe(&g,&a,(u8[]){0x0f,0x85},2);
	REQUIRE(g.link==FMT_HEARD && g.hold_until==now+1800 && notifications==2);
	REQUIRE(submit(0)==-EAGAIN);
	now=g.hold_until;
	REQUIRE(!submit(0));
	result(g.ticket,CEC_TX_STATUS_OK,false);
	REQUIRE(g.link==FMT_ACK && notifications==3);
	fmt_observe(&g,&a,(u8[]){0x58,0x7a,127},3);
	REQUIRE(g.link==FMT_ACK);
	fmt_observe(&g,&a,(u8[]){0x58,0x7a,41},3);
	fmt_observe(&g,&a,(u8[]){0x58,0x7a,42},3);
	REQUIRE(g.link==FMT_AUDIO && notifications==4);
	printf("PASS relevant peer traffic, directed ACK and AVR report are distinct\n");
	fresh(1);
	REQUIRE(!submit(0)); expire_poll();
	fmt_observe(&g,&a,(u8[]){0x5f,0x72,1},3);
	REQUIRE(g.link==FMT_HEARD && !a.log_addrs.log_addr_mask && !set_la);
	now=g.hold_until;
	REQUIRE(!submit(0));
	result(g.ticket,CEC_TX_STATUS_NACK|CEC_TX_STATUS_MAX_RETRIES,false);
	REQUIRE(g.link==FMT_HEARD && !g.consecutive && notifications==2);
	printf("PASS real broadcast can rearm unregistered client without inventing an address\n");
	return 0;
}
