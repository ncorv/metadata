import { TimelineHook, PipelineHook } from "./timeline";
import YamlEditorHook from "./yaml_editor";
import XmlEditorHook from "./xml_editor";
import KvmResizeHook from "./kvm_resize";

const Hooks = {
  Timeline: TimelineHook,
  Pipeline: PipelineHook,
  YamlEditor: YamlEditorHook,
  XmlEditor: XmlEditorHook,
  KvmResize: KvmResizeHook,
};

export default Hooks;
