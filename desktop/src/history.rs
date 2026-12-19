//! Fold an immutable previous-session snapshot with the current core counters.
//! A periodic checkpoint is never added back to the same live session.
use crate::{controller::Result, library};
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    fs,
    path::{Path, PathBuf},
};

fn value(v: &Value) -> u64 {
    v.as_u64().unwrap_or_default()
}
fn combine(base: &Value, live: &Value, now: u64, offset: [u64; 2]) -> Value {
    let mut rows = BTreeMap::new();
    for input in [base, live] {
        let age = (now / 3600000)
            .saturating_sub(value(&input["nowMs"]) / 3600000)
            .min(24) as usize;
        for row in input["policies"].as_array().into_iter().flatten() {
            let Some(name) = row["name"].as_str() else {
                continue;
            };
            let dst = rows
                .entry(name)
                .or_insert_with(|| json!({"name":name,"hourly":vec![0u64;24]}));
            for k in ["connections", "upload", "download"] {
                dst[k] = value(&dst[k]).saturating_add(value(&row[k])).into();
            }
            for k in ["peakUp", "peakDown"] {
                dst[k] = value(&dst[k]).max(value(&row[k])).into();
            }
            for i in age..24 {
                dst["hourly"][i - age] = value(&dst["hourly"][i - age])
                    .saturating_add(value(&row["hourly"][i]))
                    .into();
            }
        }
    }
    let mut items: Vec<_> = rows.into_values().collect();
    items.sort_by_key(|v| {
        std::cmp::Reverse(value(&v["upload"]).saturating_add(value(&v["download"])))
    });
    let mut out = json!({"nowMs":now,"policies":items});
    for (key, skip) in ["downloadTotal", "uploadTotal"].into_iter().zip(offset) {
        out[key] = value(&base[key])
            .saturating_add(value(&live[key]).saturating_sub(skip))
            .into();
    }
    out
}
pub struct Book {
    file: PathBuf,
    base: Value,
    offset: [u64; 2],
    saved: Option<[u64; 2]>,
    pub next: u64,
}
impl Book {
    pub fn open(home: &Path) -> Result<Self> {
        let file = home.join("traffic.kzh");
        let base = if file.exists() {
            let bytes = fs::read(&file).map_err(|_| "无法读取流量记录")?;
            serde_json::from_slice(&library::crypt(&bytes, false)?).map_err(|_| "流量记录损坏")?
        } else {
            Value::Null
        };
        Ok(Self {
            file,
            base,
            offset: [0; 2],
            saved: None,
            next: library::now() + 15,
        })
    }
    pub fn totals(&self, d: u64, u: u64) -> [u64; 2] {
        [
            value(&self.base["downloadTotal"]).saturating_add(d.saturating_sub(self.offset[0])),
            value(&self.base["uploadTotal"]).saturating_add(u.saturating_sub(self.offset[1])),
        ]
    }
    pub fn view(&self, live: &Value) -> Value {
        combine(&self.base, live, library::now() * 1000, self.offset)
    }
    fn write(&self, data: &Value) -> Result<()> {
        let enc = library::crypt(
            &serde_json::to_vec(data).map_err(|_| "无法序列化流量记录")?,
            true,
        )?;
        let tmp = self.file.with_extension("new");
        fs::write(&tmp, enc)
            .and_then(|_| fs::rename(tmp, &self.file))
            .map_err(|_| "保存流量记录失败".into())
    }
    pub fn save(&mut self, live: &Value, final_flush: bool) -> Result<()> {
        self.next = library::now() + 15;
        let t = self.totals(value(&live["downloadTotal"]), value(&live["uploadTotal"]));
        if !final_flush && self.saved == Some(t) {
            return Ok(());
        }
        let view = self.view(live);
        self.write(&view)?;
        self.saved = Some(t);
        if final_flush {
            self.base = view;
            self.offset = [0; 2];
            self.saved = None;
        }
        Ok(())
    }
    pub fn reset(&mut self, live: &Value) -> Result<()> {
        self.write(&Value::Null)?;
        self.base = Value::Null;
        self.offset = [value(&live["downloadTotal"]), value(&live["uploadTotal"])];
        self.saved = None;
        Ok(())
    }
}
#[test]
fn alignment_and_repeat() {
    let old = json!({"nowMs":3600000,"downloadTotal":100,"policies":[{"name":"D","download":100,"hourly":vec![1;24]}]});
    let live = json!({"nowMs":7200000,"downloadTotal":30,"policies":[{"name":"D","download":30,"hourly":vec![2;24]}]});
    let v = combine(&old, &live, 7200000, [5, 0]);
    assert_eq!(v["downloadTotal"], 125);
    assert_eq!(v["policies"][0]["hourly"][22], 3);
    assert_eq!(v["policies"][0]["hourly"][23], 2);
    assert_eq!(
        combine(&v, &Value::Null, 27 * 3600000, [0; 2])["policies"][0]["hourly"][0],
        0
    );
}
#[test]
fn protected_restart() {
    let dir = library::new_path(&std::env::temp_dir()).unwrap();
    fs::create_dir(&dir).unwrap();
    let mut book = Book::open(&dir).unwrap();
    let sample = json!({"downloadTotal":40,"uploadTotal":13,"policies":[]});
    book.save(&sample, false).unwrap();
    book.save(&sample, true).unwrap();
    let mut book = Book::open(&dir).unwrap();
    assert_eq!(book.totals(4, 3), [44, 16]);
    book.reset(&sample).unwrap();
    assert_eq!(book.totals(41, 14), [1, 1]);
    assert_eq!(Book::open(&dir).unwrap().totals(0, 0), [0, 0]);
    fs::remove_file(book.file).unwrap();
    fs::remove_dir(dir).unwrap();
}
