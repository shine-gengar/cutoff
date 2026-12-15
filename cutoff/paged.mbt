// Lazily allocated, fixed-size pages for the sparse per-cell columns.
//
// `new_sheet` used to zero eleven dense arrays of n cells (about 65 bytes per
// cell: 6.5 MB for a 400 x 250 sheet) before the first edit. The value column
// stays a plain Array because `eval_ast` takes `Array[Value]`, but formulas,
// texts and the three dependency indexes are mostly empty: storing them as
// pages of 256 cells means a fresh sheet only allocates a small page table and
// pays for a page the first time a cell in that page is written.

///|
const PAGED_PAGE : Int32 = 256

///|
pub struct Paged[T] {
  pages : Array[Array[T]?]
  default : T
}

///|
fn[T] new_paged(n : Int32, default : T) -> Paged[T] {
  let count = (n + PAGED_PAGE - 1) / PAGED_PAGE
  let pages : Array[Array[T]?] = Array::make(count, None)
  Paged::{ pages, default, }
}

///|
#alias("_[_]")
pub fn[T] Paged::at(self : Paged[T], i : Int32) -> T {
  match self.pages[i / PAGED_PAGE] {
    Some(page) => page[i % PAGED_PAGE]
    None => self.default
  }
}

///|
#alias("_[_]=_")
pub fn[T] Paged::set(self : Paged[T], i : Int32, v : T) -> Unit {
  let pi = i / PAGED_PAGE
  let off = i % PAGED_PAGE
  match self.pages[pi] {
    Some(page) => page[off] = v
    None => {
      let page = Array::make(PAGED_PAGE, self.default)
      page[off] = v
      self.pages[pi] = Some(page)
    }
  }
}
