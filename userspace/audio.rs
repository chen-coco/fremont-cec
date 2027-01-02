/*
 * Copyright © 2024 Valve Software
 *
 * SPDX-License-Identifier: MIT
 */

use std::sync::atomic::{AtomicBool, AtomicU8};

use cecd_proxy::CecDevice1Proxy;
use futures_util::StreamExt;
use std::time::Duration;
use tokio::time::{sleep_until, Instant};

fn select_route(logical: &[u8], target: u8, physical: u16) -> Option<(u8, u8)> {
    if physical == 0 || physical == 0xffff || !matches!(target, 0 | 5) {
        return None;
    }
    match logical {
        [source @ (4 | 8 | 11)] => Some((*source, target)),
        _ => None,
    }
}

fn settle(target: u8) -> Duration {
    // Allow Give System Audio Mode Status to resolve before defaulting to TV.
    if target == 5 { Duration::from_millis(950) } else { Duration::from_secs(7) }
}

fn link() -> Option<(u32,u8)> {
    let contents = std::fs::read_to_string("/sys/bus/cec/devices/cec0/../fremont_link").ok()?;
    let mut fields = contents.split_whitespace();
    Some((fields.next()?.parse().ok()?,fields.next()?.parse().ok()?))
}

fn may_probe(prev: Option<(u32,u8)>, now: Option<(u32,u8)>) -> bool {
    matches!((prev,now), (Some((a,_)),Some((b,0|2|3|4))) if a==b)
}


pub struct CecDevice<'a> {
    device: CecDevice1Proxy<'a>,

    has_tv: AtomicBool,

    has_audio_status: AtomicBool,
    mute: AtomicBool,
    volume: AtomicU8,
}

impl<'a> CecDevice<'a> {
    async fn current(&self) -> Option<(u8,u8)> {
        let addrs = self.device.logical_addresses().await.ok()?;
        let pa = self.device.physical_address().await.ok()?;
        let target = self.device.audio_logical_address().await.ok()?;
        select_route(&addrs, target, pa)
    }

    fn reset(&self) {
        self.has_tv.store(false, std::sync::atomic::Ordering::SeqCst);
        self.has_audio_status.store(false, std::sync::atomic::Ordering::SeqCst);
    }

    async fn probe(&self, route: (u8,u8)) {
        if self.current().await != Some(route) { return; }
        if route.1 == 5 {
            // A verified response from the actual audio target suffices. Do not
            // send a TV poll and a TV volume query on every property change.
            if let Ok((volume, mute)) = self.device.get_audio_status(5).await {
                if self.current().await != Some(route) || volume > 100 { return; }
                self.mute.store(mute, std::sync::atomic::Ordering::SeqCst);
                self.volume.store(volume, std::sync::atomic::Ordering::SeqCst);
                self.has_audio_status.store(true, std::sync::atomic::Ordering::SeqCst);
                self.has_tv.store(true, std::sync::atomic::Ordering::SeqCst);
                log::info!("Fremont: audio system 5 returned a valid volume");
            } else {
                log::warn!("Fremont: audio status unavailable");
            }
        } else if self.device.poll(0).await.is_ok() && self.current().await == Some(route) {
            // The TV might support relative control but not report a volume.
            self.has_tv.store(true, std::sync::atomic::Ordering::SeqCst);
            log::info!("Fremont: TV acknowledged, automatic volume target is TV");
        }
    }

    async fn update_state(&self) -> Result<(), anyhow::Error> {
        if !self.has_audio_status() {
            return Ok(());
        };

        let reply = self.device.get_audio_status(255).await;

        if let Ok((volume, mute)) = reply {
            self.mute.store(mute, std::sync::atomic::Ordering::SeqCst);
            self.volume
                .store(volume, std::sync::atomic::Ordering::SeqCst);
        }

        Ok(())
    }

    pub async fn open(device: u8) -> Result<Self, anyhow::Error> {
        let connection = zbus::Connection::session().await?;
        let path = format!("/com/steampowered/CecDaemon1/Devices/Cec{device}");
        let device = CecDevice1Proxy::builder(&connection)
            .path(path)?
            .build()
            .await?;

        let cec_device = Self {
            device,
            has_tv: AtomicBool::new(false),
            has_audio_status: AtomicBool::new(false),
            mute: AtomicBool::new(true),
            volume: AtomicU8::new(0),
        };

        // Start the varlink listener before waiting for the playback address.

        Ok(cec_device)
    }

    pub fn has_tv(&self) -> bool {
        self.has_tv.load(std::sync::atomic::Ordering::SeqCst)
    }

    pub fn has_audio_status(&self) -> bool {
        self.has_audio_status
            .load(std::sync::atomic::Ordering::SeqCst)
    }

    pub fn mute(&self) -> bool {
        self.mute.load(std::sync::atomic::Ordering::SeqCst)
    }

    pub fn volume(&self) -> u8 {
        self.volume.load(std::sync::atomic::Ordering::SeqCst)
    }

    pub async fn mute_toggle(&self) -> Result<(), anyhow::Error> {
        self.device.mute(255).await?;
        self.update_state().await?;

        Ok(())
    }

    pub async fn volume_up(&self) -> Result<(), anyhow::Error> {
        self.device.volume_up(255).await?;
        self.update_state().await?;

        Ok(())
    }

    pub async fn volume_down(&self) -> Result<(), anyhow::Error> {
        self.device.volume_down(255).await?;
        self.update_state().await?;

        Ok(())
    }

    pub async fn poll_logical_address(&self) -> Result<(), anyhow::Error> {
        let mut source = self.device.receive_logical_addresses_changed().await;
        let mut target = self.device.receive_audio_logical_address_changed().await;
        let mut selected = None;
        let mut pending = None;
        loop {
            let current = self.current().await;
            if current != selected {
                self.reset();
                selected = current;
                pending = current.map(|route| (Instant::now()+settle(route.1), route, link()));
            }
            tokio::select! {
                item = source.next() => if item.is_none() { break; },
                item = target.next() => if item.is_none() { break; },
                () = async {
                    match pending {
                        Some((when,_,_)) => sleep_until(when).await,
                        None => std::future::pending::<()>().await,
                    }
                } => {
                    if let Some((_,route,mark)) = pending.take() {
                        if may_probe(mark,link()) { self.probe(route).await; }
                    }
                }
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn do_not_poll_without_a_real_source() {
        for a in [vec![],vec![15],vec![0],vec![255],vec![4,8]] {
            assert_eq!(select_route(&a,5,4096),None);
        }
        for pa in [0,65535] { assert_eq!(select_route(&[4],5,pa),None); }
        assert_eq!(select_route(&[4],15,4096),None);
    }
    #[test]
    fn allow_audio_system_time_to_appear() {
        for la in [4,8,11] {
            assert_eq!(select_route(&[la],5,4096),Some((la,5)));
            assert_eq!(select_route(&[la],0,4096),Some((la,0)));
        }
        assert!(settle(0) > Duration::from_secs(5));
        assert!(settle(5) > Duration::from_millis(500));
    }
    #[test]
    fn pending_probe_is_cancelled_on_fault() {
        assert!(!may_probe(Some((0,3)),Some((1,1))));
        assert!(!may_probe(Some((0,3)),Some((1,3))));
        assert!(!may_probe(Some((1,1)),Some((1,1))));
        assert!(!may_probe(None,None));
        assert!(may_probe(Some((0,0)),Some((0,3))));
    }
}
